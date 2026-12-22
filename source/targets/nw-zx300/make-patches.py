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
BTRX_HOOK = 'Loader{anchors.fill:parent;source:"file:///system/vendor/sony-peq/ui/btrx/BtReceiverPanel.qml";onLoaded:item.attach(parent)}\n'
WIFI_ROWS_HOOK = 'Loader{source:"file:///system/vendor/sony-peq/ui/wifi/WifiRows.qml";onLoaded:item.attach(rootSetting)}\n'
# Settings > Cassette Screen opens a page (ui/cassette)
CASSETTE_ROW_HOOK = 'Loader{source:"file:///system/vendor/sony-peq/ui/cassette/CassetteRow.qml";onLoaded:item.attach(rootSetting)}\n'
CASSETTE_PANEL_HOOK = 'Loader{\nid:cassettePanelLoader\nanchors.fill:parent\nz:1002\nactive:false\nsource:"file:///system/vendor/sony-peq/ui/cassette/CassettePanel.qml"\nonLoaded:item.closed.connect(function(){pmClose(cassettePanelLoader)})\n}\n'
WIFI_PANEL_HOOK = 'Loader{\nid:wifiPanelLoader\nanchors.fill:parent\nz:1002\nactive:false\nsource:"file:///system/vendor/sony-peq/ui/wifi/WifiPanel.qml"\nonLoaded:item.closed.connect(function(){wifiPanelLoader.active=false})\n}\n'
NET_TILES_HOOK = 'Loader{id:pmTiles;z:-1;source:"file:///system/vendor/sony-peq/ui/net/LibraryTiles.qml";onLoaded:item.attach(base)}\n'   # id; under the lifted tile
# id pmPower: Sony's player options call pmPower.item.lookUpLyrics() (ui/lyrics)
POWER_MENU_HOOK = ('Loader{\nid:pmPower\nanchors.fill:parent\nsource:"file:///system/vendor/sony-peq/ui/net/PowerMenu.qml"\n'
                   'onLoaded:item.dialog=Qt.binding(function(){return loader.item})\n}\n')
NET_HOME_HOOK = ('Loader{id:netLoader;anchors.fill:parent;source:"file:///system/vendor/sony-peq/ui/net/NetHome.qml";onLoaded:item.attach(root)}\n'
                 'function closePeqPanel(){return !!(netLoader.item&&netLoader.item.back())}\n'
                 'function openNetPanel(k){if(netLoader.item)netLoader.item.openPanel(k)}\n')
ALL_TRACKS_SHIM ='import "file:///system/vendor/sony-peq/ui/search" as Search\nSearch.AllTracks{}\n'
DSEE_UI = 'file:///system/vendor/sony-peq/ui/dsee/'
DSEE_ROW_HOOK = 'Loader{source:"%sDseeRow.qml";onLoaded:item.attach(rootSetting)}\n' % DSEE_UI
BT_ROW_HOOK = 'Loader{source:"%sBtEffectsRow.qml";onLoaded:item.attach(rootSetting)}\n' % DSEE_UI
DSEE_LIST_STATE = 'Loader{id:pmDsee;source:"%sDseeState.qml"}\n' % DSEE_UI
BT_LIST_STATE = 'Loader{id:pmBt;source:"%sBtState.qml"}\n' % DSEE_UI
PM_TEXT = 'file:///system/vendor/sony-peq/ui/i18n/PatchmanText.js'
DSEE_PAGE_HOOK = 'Loader{source:"%sDseePage.qml";onLoaded:item.attach(base,soundSettingHeader,pullDown,heading,typeImage,explanation,dseeHxSwitch)}\n' % DSEE_UI
DCPHASE_PAGE_HOOK = 'Loader{source:"%sBtUnavailable.qml";onLoaded:item.attach(base,soundSettingHeader,dcPhaseLinearizerSwitch)}\n' % DSEE_UI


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
    t = hold_keys_row(t)
    return with_line(t, 'Loader{id:pmKbNames;source:"%sKeyboardNames.qml"}\n'
                        'function closePeqPanel(){return !!(pmKbNames.item&&pmKbNames.item.close())||!!(pmHold.item&&pmHold.item.close())}\n'
                        % KEYBOARDS_UI)


HOLD_KEYS_ROW_DESC = (' r45: under Sony\'s HOLD row, Patchman\'s "Buttons Locked by HOLD" row (ui/settings/HoldKeys.qml, '
                      'shown where Sony shows its HOLD row), whose page Back closes.')


def hold_keys_row(t):
    """add Buttons Locked by HOLD row and page under Sony's HOLD touch row (010027)"""
    lines = t.splitlines(keepends=True)
    at = [i for i, l in enumerate(lines) if l.strip() == 'onClicked: disableScreenTouchDuringHoldOnOffToggled()']
    assert len(at) == 1, at
    end = next(i for i in range(at[0], len(lines)) if lines[i].strip() == '}')
    indent = lines[end][:len(lines[end]) - len(lines[end].lstrip())]
    row = indent + ('Loader{id:pmHold;visible:is_available_hw_hold_sw;'
                    'source:"file:///system/vendor/sony-peq/ui/settings/HoldKeys.qml"}\n')
    return ''.join(lines[:end + 1]) + row + ''.join(lines[end + 1:])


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


LYRICS_ICON = 'file:///system/vendor/sony-peq/ui/lyrics/lookup.png'
GOTO_ICON = 'file:///system/vendor/sony-peq/ui/common/goto_icon.png'


def lyrics_menu(t):
    """add Look up lyrics after Display Lyrics in the option menu (0x60eaae, 2896 bytes)"""
    # Display Lyrics found by its icon, Look up lyrics calls pmPower
    m = re.search(r'coverIcon:go\?"(data:image/png;base64,([A-Za-z0-9+/=]+))":', t)
    assert m, 'Go to icon'
    import base64
    icon = (HERE / 'ui/common/goto_icon.png').read_bytes()
    assert base64.b64decode(m.group(2)) == icon, 'ui/common/goto_icon.png is not v1.5.1\'s Go to icon'
    t = once(t, m.group(1), GOTO_ICON)
    t = once(t, 'console.log("opacity area click")\n', '')
    t = once(t, 'if(row.goTo){base.closed();cassetteMainWindow.openGoTo();return}\n',
             'if(row.goTo){base.closed();cassetteMainWindow.openGoTo();return}\n'
             'if(row.originalIndex<0){base.closed();pmPower.item.lookUpLyrics();return}\n')
    m = re.search(r'tempModel\.append\(\{goTo:go,.*?\}\)\n', t, re.S)
    assert m, 'menu row'
    t = once(t, m.group(0), m.group(0) +
             'if(/show_lyrics/.test(base.model.coverIcon(i)))tempModel.append({goTo:false,list_data:PathLabels.tr("Look up lyrics"),originalIndex:-1,'
             'level:1,groupL1:base.model.parentIndex(i),type:base.model.type(i),coverIcon:"%s"})\n' % LYRICS_ICON)
    return t, (' r50: Look up lyrics after Display Lyrics in the player\'s options (ui/lyrics/LyricsLookup.qml, '
               'through the main window\'s pmPower); v1.5.1\'s Go to icon is ui/common/goto_icon.png and the '
               'menu\'s log line is gone, to make room.')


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
    # If network player is active, then its format replaces Sony's
    t = once(t, 'Rectangle{\nwidth: 480\nheight: 54\n', 'Rectangle{\nid: volumeRect\nreadonly property string qualityText: extras.item && extras.item.netFormat ? extras.item.netFormat : soundQualityText\nreadonly property bool qualityHiRes: extras.item && extras.item.netFormat ? extras.item.netHiRes : isHighResolution\nwidth: 480\nheight: 54\n')
    t = once(t, 'x: soundQualityText.length ? 3 : 0\ny: soundQualityText.length ? -7 : 0\nscale: soundQualityText.length ? 0.75 : 1\n',
             'x: volumeRect.qualityText.length ? 3 : 0\ny: volumeRect.qualityText.length ? -7 : 0\nscale: volumeRect.qualityText.length ? 0.75 : 1\n')
    t = once(t, 'text: soundQualityText\ncolor: isHighResolution ? viewstyle.textcolor.Y1 : viewstyle.textcolor.L1\n',
             'text: volumeRect.qualityText\ncolor: volumeRect.qualityHiRes ? viewstyle.textcolor.Y1 : viewstyle.textcolor.L1\n')
    # Sony's BLUETOOTH / USB AUDIO label placed like the badge (row 1 at 75% with format text)
    t = once(t, 'id: outputTypeLabel\nwidth: 114\n', 'id: outputTypeLabel\nx: volumeRect.qualityText.length ? 3 : 0\ny: volumeRect.qualityText.length ? -7 : 0\nscale: volumeRect.qualityText.length ? 0.75 : 1\ntransformOrigin: Item.TopLeft\nsmooth: true\nwidth: 114\n')
    t = once(t, 'anchors.leftMargin: outputType === "HeadPhone" ? 12 : 114\nanchors.verticalCenter: parent.verticalCenter\nanchors.verticalCenterOffset: visibleBalanceIcon ? 8 : 0\n',
             'anchors.leftMargin: outputType === "HeadPhone" || outputTypeLabel.visible ? 12 : 114\nanchors.verticalCenter: parent.verticalCenter\nanchors.verticalCenterOffset: visibleBalanceIcon || outputTypeLabel.visible ? 8 : 0\n')
    # Sony's DSEE logo while DSEE is active (ui/topbar/DseeBadge.qml)
    t = once(t, 'fillMode: Image.Pad\n}\nSCmnLabel {\n',
             'fillMode: Image.Pad\n}\nLoader {\nid: dsee\nsource: "file:///system/vendor/sony-peq/ui/topbar/DseeBadge.qml"\nonLoaded: item.attach(volumeRect, balanceIcon, outputTypeLabel, extras)\n}\nSCmnLabel {\n')
    t = once(t, 'anchors.leftMargin: outputType === "HeadPhone" || outputTypeLabel.visible ? 12 : 114\nanchors.verticalCenter: parent.verticalCenter\nanchors.verticalCenterOffset: visibleBalanceIcon || outputTypeLabel.visible ? 8 : 0\n',
             'anchors.leftMargin: outputType === "HeadPhone" || outputTypeLabel.visible || dsee.item && dsee.item.visible ? 12 : 114\nanchors.verticalCenter: parent.verticalCenter\nanchors.verticalCenterOffset: visibleBalanceIcon || outputTypeLabel.visible || dsee.item && dsee.item.visible ? 8 : 0\n')
    write('5fefd6-status-bar.json', before, t,
          'NW-ZX300: restore Sony volume bar (Numeric mode); with the balanced jack and format text, BALANCED badge on row 1 at 75% and format text on row 2; without format text, the badge keeps Sony\'s position and size. r40: Sony\'s BLUETOOTH and USB AUDIO labels the same way. r41: Sony\'s DSEE HX / DSEE Ultimate logo (ui/topbar/DseeBadge.qml) while DSEE processes the playback (held for the track through a pause), on row 1 after the badge or label or in the badge\'s place, centred on the badge\'s pill.')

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
    # Sony's lyrics mark also for timed lyrics beside the file
    t = once(t, 'property int labelArtistWidth: base.compactMetadata && (base.modeHiRes || base.lyrics_status === 2) ? 372 : 464\n',
             'property int labelArtistWidth: (base.compactMetadata && base.modeHiRes) || lyricsImage.visible ? 372 : 464\n')
    t = once(t, 'id: lyricsImage\nvisible: base.lyrics_status === 2 ? true : false\n'
                'anchors {right: base.compactMetadata ? labelArtist.left : labelAlbum.left; top: base.compactMetadata ? labelArtist.top : labelAlbum.top}\n',
             'id: lyricsImage\nvisible: base.lyrics_status === 2 || pmMark.timed\n'
             'anchors {right: labelArtist.left; top: labelArtist.top}\n')
    t = with_line(t, 'Loader{id:pmMark;readonly property bool timed:!!item&&item.timed;'
                     'source:"file:///system/vendor/sony-peq/ui/lyrics/LyricsMark.qml";'
                     'onLoaded:{item.screen=Qt.binding(function(){return base.parent});item.icon=lyricsImage}}\n')
    write('6315a1-player-title.json', before, t,
          'NW-ZX300 r41: the player screen\'s title at Sony\'s own size (34 px on a 47 px row, as on the digital level meter screen), also in v1.5.1\'s compact metadata. '
          'r50: Sony\'s lyrics mark also for a song with timed lyrics beside its file (ui/lyrics/LyricsMark.qml), left of the artist on every player screen; a tap on it opens Display Lyrics.')

    # Sony's synced lyrics screen (0x635fb6) becomes our Lyrics page
    before = sony(0x635fb6)
    t = drop_inline_comments(before)
    popup_from = t.index('    Item {\n        id: backGround\n')
    popup_to = t.index('    NavigationBar {\n        id: footer\n')
    t = (t[:popup_from]
         + '    Loader{id:pmLyrics;anchors{left:parent.left;right:parent.right;top:parent.top;topMargin:item?item.pageTop:0;bottom:footer.top}'
           'source:"file:///system/vendor/sony-peq/ui/lyrics/SyncLyrics.qml";onLoaded:item.attach(syncLyricDisp,p)}\n'
         + t[popup_to:])
    calls_from = t.index('    function lyricDispEmpty()')
    calls_from = t.rindex('\n', 0, calls_from) + 1
    anim = '    NumberAnimation { id: anim; target: view; property: "contentY"; duration: p.list_animation_duration }\n'
    calls_to = t.index(anim) + len(anim)
    t = (t[:calls_from]
         + '    property int pm_state: 0\n'
           '    property bool pm_timed: false\n'
           '    function pmShow(s,timed,jumps){pm_state=s;if(timed!==undefined)pm_timed=timed;if(jumps!==undefined)p.is_enable_index_jump=jumps;'
           'syncLyricDisp.target_current_index=syncLyricDisp.sync_lyric_current_index}\n'
           '    function lyricDispEmpty(){pmShow(1,false,false)}\n'
           '    function lyricDispInvalid(){pmShow(2,false,false)}\n'
           '    function lyricDispInit(){pmShow(0,false,false)}\n'
           '    function lyricDispScrollPositionReset(){pmShow(3,false,false)}\n'
           '    function lyricDispNotScroll(){pmShow(3)}\n'
           '    function lyricDispScrollAnimationOff(){pmShow(3,true,true)}\n'
           '    function lyricDispScrollAnimationOn(){pmShow(3,true)}\n'
           '    function animationScroll(){pmShow(3,true)}\n'
           '    function scrollPositionChange(){}\n'
         + t[calls_to:])
    for line in ('        property int lyric_disp_line: view.height / line_spacing + 1\n',
                 '        property real correction_scroll: (line_spacing * lyric_disp_line - view.height) / 2\n'):
        t = once(t, line, '')
    t = once(t, '        onBack: syncLyricDisp.backButtonClicked()\n',
             '        onBack: pmLyrics.item?pmLyrics.item.close():syncLyricDisp.backButtonClicked()\n')
    # nothing left that names what was cut
    gone = re.findall(r'\b(view|backGround|popupArea|noLyricDisp|nonLyricInfo|anim|lyricsOff|indicator|delegate|listItem|upperMaskImage|lowerMaskImage)\b', t)
    assert not gone, gone
    write('635fb6-lyrics.json', before, t,
          'NW-ZX300 r50: Sony\'s synced lyrics screen (Display Lyrics) opens as the network player\'s Lyrics page '
          '(ui/lyrics/SyncLyrics.qml): a header with the cover, title, artist and play button, the line being sung '
          'bold and larger, growing in as the next comes and scrolling to the middle, the page opening from the '
          'player screen and closing back into it (Back plays it backwards, then Sony\'s Back); Sony\'s popup (frame, '
          'list, masks, "no lyrics" box, close button) is not made: the functions Sony\'s player calls keep only what '
          'they are told (pm_state, pm_timed, the line followed, whether a tap may jump). Comments removed to fit the slot.')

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
        if off == 0x65ad72:          # Text Input row names the checked keyboards
            t, desc = text_input_row(t), desc + KEYBOARDS_ROW_DESC + HOLD_KEYS_ROW_DESC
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
    # If network player plays or is paused, then its state replaces Sony's
    t = once(t, '    property string nativeName: ""\n', '    property string nativeName: ""\n    property string overrideName: ""\n    property string sonyName: ""\n    onOverrideNameChanged: playbackRefresh.restart()\n')
    t = once(t, '        nativeName = selected\n', '        sonyName = selected\n        nativeName = overrideName.length ? overrideName : selected\n')
    write('PlaybackGlyph.json', before, t, 'NW-ZX300: draw the play/pause status glyphs at native size (pause 18 px instead of 22 px); show the network player\'s play/pause state while the bar shows it (overrideName); r41: Sony\'s own icon kept as sonyName.')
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

    # Bluetooth receiver screen (0x694701, no root id) loads the Now Playing panel
    before = sony(6899457)
    lines = drop_comment_lines(before).splitlines(keepends=True)
    assert lines[-1].strip() == '}'
    write('694701-bt-receiver.json', before, ''.join(lines[:-1]) + BTRX_HOOK + lines[-1],
          'NW-ZX300: the Bluetooth receiver screen loads the Now Playing panel; whole-line comments removed to fit the slot.')
    ############
    # Launcher #
    ############
    # Launcher starts the Bluetooth bridge and the list search helper
    before = (SRC / 'src/runtime/player-launch.sh').read_text()
    t = once(before, 'if [ -x /system/vendor/patchman/goto-target ]; then\n    /system/vendor/patchman/goto-target serve /db/MTPDB.dat /data/sony-peq/runtime </dev/null >/dev/null 2>&1 &\nfi\n',
             'if [ -x /system/vendor/patchman/goto-target ]; then\n    /system/vendor/patchman/goto-target serve /db/MTPDB.dat /data/sony-peq/runtime </dev/null >/dev/null 2>&1 &\nfi\n'
             '# NW-ZX300 port: Bluetooth receiver bridge (one per boot; it exits if one is running).\n'
             'if [ -x /system/vendor/patchman/btrx ]; then\n    /system/vendor/patchman/btrx </dev/null >/data/sony-peq/runtime/btrx.log 2>&1 &\nfi\n'
             '# NW-ZX300 port: list search through Sony\'s media store (one per boot).\n'
             'if [ -x /system/vendor/patchman/listsearch ]; then\n    /system/vendor/patchman/listsearch </dev/null >/data/sony-peq/runtime/listsearch.log 2>&1 &\nfi\n')
    # Export helper logs with our other diagnostics
    t = once(t, 'for file in battery-diagnostic.json ', 'for file in btrx.log listsearch.log battery-diagnostic.json ')
    # Wi-Fi daemon (wifid, setuid root)
    t = once(t, 'if [ -x /system/vendor/patchman/listsearch ]; then\n    /system/vendor/patchman/listsearch </dev/null >/data/sony-peq/runtime/listsearch.log 2>&1 &\nfi\n',
             'if [ -x /system/vendor/patchman/listsearch ]; then\n    /system/vendor/patchman/listsearch </dev/null >/data/sony-peq/runtime/listsearch.log 2>&1 &\nfi\n'
             '# NW-ZX300 port: Wi-Fi daemon (setuid root, one per boot).\n'
             'if [ -x /system/vendor/patchman/wifid ]; then\n    /system/vendor/patchman/wifid </dev/null >>/data/sony-peq/runtime/wifid.log 2>&1 &\nfi\n')
    t = once(t, 'for file in btrx.log listsearch.log ', 'for file in btrx.log listsearch.log wifid.log ')
    # Network player (netplayd) as the player's own user, log restarts each boot
    t = once(t, 'if [ -x /system/vendor/patchman/wifid ]; then\n    /system/vendor/patchman/wifid </dev/null >>/data/sony-peq/runtime/wifid.log 2>&1 &\nfi\n',
             'if [ -x /system/vendor/patchman/wifid ]; then\n    /system/vendor/patchman/wifid </dev/null >>/data/sony-peq/runtime/wifid.log 2>&1 &\nfi\n'
             '# NW-ZX300 port: network player (YouTube Music, DLNA receiver; one per boot).\n'
             'if [ -x /system/vendor/patchman/netplayd ]; then\n    /system/vendor/patchman/netplayd serve </dev/null >/data/sony-peq/runtime/netplayd.log 2>&1 &\nfi\n')
    t = once(t, 'for file in btrx.log listsearch.log wifid.log ', 'for file in btrx.log listsearch.log wifid.log netplayd.log ')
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
    # Modified player only gets our hook (native/apphook.cpp): track hand-off and side buttons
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
    t = once(t, 'if [ -x /system/vendor/patchman/netplayd ]; then\n    /system/vendor/patchman/netplayd serve </dev/null >/data/sony-peq/runtime/netplayd.log 2>&1 &\nfi\n',
             'if [ -x /system/vendor/patchman/netplayd ]; then\n    /system/vendor/patchman/netplayd serve </dev/null >/data/sony-peq/runtime/netplayd.log 2>&1 &\nfi\n'
             '# NW-ZX300 port r40: llusbdac, the low-latency USB DAC: loads its module once per boot (setuid root),\n'
             '# so Sony\'s USB DAC mode uses it. No interface; /data/sony-peq/runtime/llusbdac-off keeps Sony\'s own.\n'
             'if [ -x /system/vendor/patchman/llusbdac ]; then\n    /system/vendor/patchman/llusbdac </dev/null >/data/sony-peq/runtime/llusbdac.log 2>&1 &\nfi\n')
    t = once(t, 'for file in btrx.log listsearch.log wifid.log netplayd.log ', 'for file in btrx.log listsearch.log wifid.log netplayd.log llusbdac.log ')
    # Helper logs go to RAM (/tmp/patchman-log) unless debug is on
    t = once(t, '    if [ -r "/data/sony-peq/runtime/$file" ]; then\n',
             '    if [ "${PATCHMAN_DEBUG:-0}" = 1 ] && [ -r "/data/sony-peq/runtime/$file" ]; then\n')
    t = once(t, '# NW-ZX300 port: Bluetooth receiver bridge (one per boot; it exits if one is running).\n',
             '# NW-ZX300 port r41: the helpers\' logs, in RAM unless debugging (log-policy.sh).\n'
             'PM_LOG=/tmp/patchman-log\n'
             'if [ "${PATCHMAN_DEBUG:-0}" = 1 ]; then\n'
             '    PM_LOG=/data/sony-peq/runtime\n'
             '    if command -v pm_cap_log >/dev/null 2>&1; then pm_cap_log "$PM_LOG/wifid.log" 262144; fi\n'
             'else\n'
             '    (rm -f /data/sony-peq/runtime/btrx.log /data/sony-peq/runtime/listsearch.log /data/sony-peq/runtime/wifid.log /data/sony-peq/runtime/netplayd.log /data/sony-peq/runtime/llusbdac.log) 2>/dev/null\n'
             'fi\n'
             '(mkdir -p "$PM_LOG") 2>/dev/null\n'
             '# NW-ZX300 port: Bluetooth receiver bridge (one per boot; it exits if one is running).\n')
    for name, mode in (('btrx', '>'), ('listsearch', '>'), ('wifid', '>>'), ('netplayd serve', '>'), ('llusbdac', '>')):
        exe, log = name.split()[0], name.split()[0] + '.log'
        new_mode = '>>' if exe in ('wifid', 'netplayd') else '>'
        t = once(t, f'/system/vendor/patchman/{name} </dev/null {mode}/data/sony-peq/runtime/{log} 2>&1 &\n',
                 f'/system/vendor/patchman/{name} </dev/null {new_mode}"$PM_LOG/{log}" 2>&1 &\n')
    # pmboost (setuid root, player's group only, drops root at once): CPU floor at max while touched
    t = once(t, '    /system/vendor/patchman/llusbdac </dev/null >"$PM_LOG/llusbdac.log" 2>&1 &\nfi\n',
             '    /system/vendor/patchman/llusbdac </dev/null >"$PM_LOG/llusbdac.log" 2>&1 &\nfi\n'
             '# NW-ZX300 port r42: pmboost, the CPU at its top speed while the screen is touched (setuid root,\n'
             '# leaves root at once; one per boot). /data/sony-peq/runtime/boost-off turns it off.\n'
             'if [ -x /system/vendor/patchman/pmboost ]; then\n    /system/vendor/patchman/pmboost </dev/null >"$PM_LOG/pmboost.log" 2>&1 &\nfi\n'
             '# NW-ZX300 port r43: the card emulator\'s bridge (one per boot): cards in /contents/NFC, the\n'
             '# panel\'s state in /tmp/patchman-nfc/ui; the emulation is the NfcService preload.\n'
             'if [ -x /system/vendor/patchman/pmnfc ]; then\n    /system/vendor/patchman/pmnfc serve </dev/null >"$PM_LOG/pmnfc.log" 2>&1 &\nfi\n')
    # pmkeep starts the helpers and starts one again when it dies
    for a, b in (('# NW-ZX300 port: Bluetooth receiver bridge (one per boot', '# NW-ZX300 port: network player (YouTube Music'),
                 ('# NW-ZX300 port r42: pmboost', '/system/vendor/patchman/pmnfc serve </dev/null >"$PM_LOG/pmnfc.log" 2>&1 &\nfi\n')):
        i = t.index(a)
        j = t.index(b, i) + (len(b) if b.endswith('fi\n') else 0)
        t = t[:i] + t[j:]
    t = once(t, '(mkdir -p "$PM_LOG") 2>/dev/null\n',
             '(mkdir -p "$PM_LOG") 2>/dev/null\n'
             '# NW-ZX300 port: Bluetooth receiver bridge, list search, Wi-Fi, touch boost and card emulator helpers\n'
             '# (started again when one dies)\n'
             'if [ -x /system/vendor/patchman/pmkeep ]; then\n'
             '    for helper in btrx listsearch pmboost pmnfc; do (: > "$PM_LOG/$helper.log") 2>/dev/null; done\n'
             '    /system/vendor/patchman/pmkeep /system/vendor/patchman "$PM_LOG" btrx listsearch wifid pmboost "pmnfc serve" </dev/null >/dev/null 2>&1 &\n'
             'fi\n')
    # The player's console log (qt.log) too
    t = once(t, 'netplayd.log llusbdac.log ', 'netplayd.log llusbdac.log pmboost.log pmnfc.log qt.log qt.log.1 ')
    t = once(t, '/data/sony-peq/runtime/llusbdac.log) 2>/dev/null', '/data/sony-peq/runtime/llusbdac.log /data/sony-peq/runtime/pmboost.log /data/sony-peq/runtime/pmnfc.log /data/sony-peq/runtime/qt.log /data/sony-peq/runtime/qt.log.1) 2>/dev/null')
    write('launcher-helpers.json', before, t, "NW-ZX300: start the Bluetooth receiver bridge (btrx), the list search helper (listsearch), the Wi-Fi daemon (wifid) and the network player (netplayd) with the modified player; export their logs as sony_btrx.log, sony_listsearch.log, sony_wifid.log and sony_netplayd.log (r41: only with /contents/Patchman-debug or Nextman-debug; otherwise the logs are in RAM, /tmp/patchman-log, and nothing is exported); start Sony's own player when the HOLD switch is on at start-up instead of when USB is connected (r23); preload Patchman's hook into the modified player (r28); load llusbdac for Sony's USB DAC mode, its log exported as sony_llusbdac.log (r40); fixed 16 ms animation steps in the modified player (QSG_FIXED_ANIMATION_STEP=1) when /data/sony-peq/runtime/fixed-step-on exists (r41, opt-in until measured on the player); r42: pmboost, the CPU at its top speed while the screen is touched (setuid root, leaves root at once; /data/sony-peq/runtime/boost-off turns it off); r43: pmnfc serve, the card emulator's bridge; pmkeep starts these helpers (all but netplayd and llusbdac) and starts one again when it dies. r48 (owner, 2026-12-05): the player's own console log (Patchman's QML messages, libpm_apphook's qt.log), kept on the data partition while debugging, is exported as sony_qt.log and sony_qt.log.1 too, and removed with the others when not debugging.")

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
    # Settings (0x649c14): Wi-Fi category after Bluetooth (WifiRows.qml)
    before = v151(6593556)
    t = once(before, 'function closePeqPanel(){\nif(sortPanelLoader.active){\n',
             'function openWifiPanel(){wifiPanelLoader.active=true}\n'
             'function closePeqPanel(){\n'
             'if(wifiPanelLoader.active){\nif(!wifiPanelLoader.item||wifiPanelLoader.item.close())wifiPanelLoader.active=false\nreturn true\n}\n'
             'if(sortPanelLoader.active){\n')
    t = once(t, '}\n}\nSettingItemCategory{\nid:functionCategory\n',
             '}\n}\n' + WIFI_ROWS_HOOK + 'SettingItemCategory{\nid:functionCategory\n')
    lines = t.splitlines(keepends=True)
    assert lines[-1] == '}' or lines[-1].strip() == '}', lines[-1]
    t = ''.join(lines[:-1]) + WIFI_PANEL_HOOK + lines[-1]
    # Sound: DSEE Ultimate row after Sound Settings (ui/dsee/DseeRow.qml)
    t = once(t, 'SettingItemNormal{\nvisible:hasFeatureUserPreset\n', DSEE_ROW_HOOK + BT_ROW_HOOK + 'SettingItemNormal{\nvisible:hasFeatureUserPreset\n')
    # v1.5.1 Cassette Screen checkbox becomes a row opening the cassette page (CassetteRow.qml)
    t = once(t, 'SettingItemCheckbox{\ntitle:"Cassette Screen"\n'
                'description:rootSetting.modCassettePreferences?(rootSetting.modCassettePreferences.error.length?rootSetting.modCassettePreferences.error:"Show cassette while HOLD is on"):"Loading..."\n'
                'checked:!!(rootSetting.modCassettePreferences&&rootSetting.modCassettePreferences.cassetteEnabled)\n'
                'enabled:!!(rootSetting.modCassettePreferences&&rootSetting.modCassettePreferences.ready&&!rootSetting.modCassettePreferences.saving)\n'
                'onClicked:rootSetting.modCassettePreferences.saveCassetteEnabled(!rootSetting.modCassettePreferences.cassetteEnabled)\n'
                'onEdgeReleased:rootSetting.onReleased()\nonEdgeCanceled:rootSetting.onReleased()\n'
                'onPressedYPosition:rootSetting.pressedYPosition(posY)\nonMovedYPosition:rootSetting.movingYPosition(posY)\n}\n',
             CASSETTE_ROW_HOOK)
    # v1.5.1 Settings rows in Sony's language
    t = translated(t, PM_TEXT, [
        ('title:"Sorting Options"', 'title:PmText.t("Sorting Options")+viewstyle.empty_string'),
        ('description:"Album order inside an artist"', 'description:PmText.t("Album order inside an artist")+viewstyle.empty_string'),
        ('title:"Parametric EQ"', 'title:PmText.t("Parametric EQ")+viewstyle.empty_string'),
        ('description:"On / Off and .txt profiles"', 'description:PmText.t("On / Off and .txt profiles")+viewstyle.empty_string')])
    # While llusbdac plays, Direct Source row on and disabled
    t = once(t, 'checked:isSourceDirectOn\nenabled:!is_usb_audio_connect\ncheckboxHideWhenDisabled:true\n',
             'checked:isSourceDirectOn||pmLlOn\nenabled:!is_usb_audio_connect&&!pmLlOn\ncheckboxHideWhenDisabled:!pmLlOn\n')
    t = with_line(t, 'property bool pmLlOn:pmLl.item?pmLl.item.on:false\n'
                     'Loader{id:pmLl;source:"file:///system/vendor/sony-peq/ui/usbdac/UsbDacDirect.qml"}\n')
    t = fit_settings_list(t)       # fits above the 72 px navigation bar
    # Our pages open and close with Sony's Settings fade (PanelFade.qml)
    t = once(t, 'function openWifiPanel(){wifiPanelLoader.active=true}\n',
             'function openWifiPanel(){pmOpen(wifiPanelLoader)}\n'
             'function pmOpen(l){if(pmFade.item)pmFade.item.open(l);else l.active=true}\n'
             'function pmClose(l){if(pmFade.item)pmFade.item.close(l);else l.active=false}\n')
    t = once(t, 'wifiPanelLoader.item.close())wifiPanelLoader.active=false\n', 'wifiPanelLoader.item.close())pmClose(wifiPanelLoader)\n')
    t = once(t, '!sortPanelLoader.item.saving)sortPanelLoader.active=false\n', '!sortPanelLoader.item.saving)pmClose(sortPanelLoader)\n')
    t = once(t, 'peqPanelLoader.active=false\nreturn true\n}\n', 'pmClose(peqPanelLoader)\nreturn true\n}\n')
    t = once(t, 'onClicked:sortPanelLoader.active = true\n', 'onClicked:pmOpen(sortPanelLoader)\n')
    t = once(t, 'onClicked:peqPanelLoader.active = true\n', 'onClicked:pmOpen(peqPanelLoader)\n')
    for close in ('peqPanelLoader.active = false', 'sortPanelLoader.active=false', 'wifiPanelLoader.active=false'):
        t = once(t, 'item.closed.connect(function(){%s})' % close, 'item.closed.connect(function(){pmClose(%s)})' % close.split('.')[0])
    t = with_line(t, 'Loader{id:pmFade;source:"file:///system/vendor/sony-peq/ui/settings/PanelFade.qml";onLoaded:item.attach(rootSetting,blindState,controller)}\n')
    # Cassette page (ui/cassette/CassettePanel.qml) opens like Wi-Fi's
    t = once(t, 'function openWifiPanel(){pmOpen(wifiPanelLoader)}\n',
             'function openWifiPanel(){pmOpen(wifiPanelLoader)}\nfunction openCassettePanel(){pmOpen(cassettePanelLoader)}\n')
    t = once(t, 'function closePeqPanel(){\n',
             'function closePeqPanel(){\nif(cassettePanelLoader.active){\nif(!cassettePanelLoader.item||cassettePanelLoader.item.close())pmClose(cassettePanelLoader)\nreturn true\n}\n')
    lines = t.splitlines(keepends=True)
    t = ''.join(lines[:-1]) + CASSETTE_PANEL_HOOK + lines[-1]
    write('649c14-wifi-settings.json', before, t,
          'NW-ZX300: Settings gets a Wi-Fi category after Bluetooth (ui/wifi/WifiRows.qml) and the Wi-Fi page as a panel (ui/wifi/WifiPanel.qml) that Sony\'s back key closes; Sound gets a DSEE Ultimate row after Sound Settings (ui/dsee/DseeRow.qml, r36); v1.5.1\'s rows follow Sony\'s language (ui/i18n, r36); Direct Source shows on and locked while USB DAC mode plays through llusbdac (ui/usbdac/UsbDacDirect.qml, r40). r41: the Wi-Fi, Sorting Options and Parametric EQ pages open and close with Sony\'s transition between its Settings screens (ui/settings/PanelFade.qml drives Sony\'s TransitFaderAnimation; Settings\' blind on Back). r45: v1.5.1\'s Cassette Screen checkbox is a row (ui/cassette/CassetteRow.qml) that opens the cassette\'s page (ui/cassette/CassettePanel.qml: the switch and the tape for each format) as a panel; no Card emulator row (r43 had one under Sony\'s NFC checkbox): the card emulator is the Home screen\'s tile.')

    ###########
    # Top Bar #
    ###########
    # Sony's Wi-Fi strength icon while connected (ui/topbar/WifiGlyph.qml)
    before = (SRC / 'src/ui/topbar/RightCluster.qml').read_text()
    t = once(before, '            SpeakerGlyph { anchors.verticalCenter: parent.verticalCenter }\n',
             '            // Sony\'s volume mark (high gain: its H mark), 25% larger, cropped to its ink\n'
             '            SpeakerGlyph { anchors.verticalCenter: parent.verticalCenter; visible: !volumeMark.visible }\n'
             '            Item {\n'
             '                id: volumeMark\n'
             '                objectName: "compactVolumeMark"\n'
             '                anchors.verticalCenter: parent.verticalCenter\n'
             '                visible: volumeMarkImage.status === Image.Ready\n'
             '                // ink: 16x11 at 10,10 (high gain 22x18 at 4,3) of 30x28\n'
             '                width: visible ? (cluster.highGain ? 28 : 20) : 0\n'
             '                height: 23\n'
             '                clip: true\n'
             '                Image {\n'
             '                    id: volumeMarkImage\n'
             '                    objectName: "compactVolumeMarkImage"\n'
             '                    x: cluster.highGain ? -5 : -13\n'
             '                    y: -4\n'
             '                    width: 38\n'
             '                    height: 35\n'
             '                    smooth: true\n'
             '                    source: cluster.imagePath + (cluster.highGain ? "ic_volumebar_input_balance_high.png" : "ic_volumebar_volume_mark.png")\n'
             '                }\n'
             '            }\n')
    # Compact cluster: 6 px between groups and wireless icons, 2 px either side of the volume
    t = once(t, '    spacing: 8\n    height: 28\n', '    spacing: 6\n    height: 28\n')
    t = once(t, '        height: cluster.height\n        spacing: 8\n', '        height: cluster.height\n        spacing: 6\n')
    t = once(t, '        width: Math.ceil(volumeContent.implicitWidth) + 12\n', '        width: Math.ceil(volumeContent.implicitWidth) + 4\n')
    t = once(t, '            hasWireless = found\n', '            if (wifiGlyph.enabledIcon) found = true\n            hasWireless = found\n')
    # Network player play/pause glyph and format for the status bar
    t = once(t, 'import "HeaderLayout.js" as Layout\n', 'import "HeaderLayout.js" as Layout\nimport "../net"\nimport "../nfc" as Nfc\n')
    # Only the visible top bar polls
    t = once(t, '    BatteryState { id: batteryState; visible: false }\n',
             '    BatteryState { id: batteryState; visible: false }\n'
             '    NetState { id: netTop; objectName: "compactNetState"; interval: netTop.active ? 1000 : 3000; polling: cluster.visible && netTop.screenLit }\n'
             '    Nfc.NfcState { id: nfcTop; objectName: "compactNfcState"; refreshOnStart: false; interval: 2000; active: cluster.visible && netTop.screenLit }\n'
             '    // r41: the bar shows the source that last started playing, paused or not, until the other one\n'
             '    // starts: netplayd\'s "owner" ("net" from the moment the network player starts, "sony" from\n'
             '    // the moment Sony\'s player takes over); without it (an older netplayd), the network player\n'
             '    // starting to play (or a new track while it plays) or Sony\'s own play icon coming on.\n'
             '    // "sony" at start-up unless the network player plays. Its glyph, the status bar\'s format\n'
             '    // text and hi-res colour (netFormat, netHiRes) and the DSEE logo\'s pause hold follow it.\n'
             '    property string lastStarted: "sony"\n'
             '    readonly property string owner: netTop.s.owner === "net" || netTop.s.owner === "sony" ? netTop.s.owner : lastStarted\n'
             '    readonly property bool netShown: owner === "net" && netTop.active\n'
             '    readonly property string netStart: netTop.playing ? "seq " + netTop.s.seq : ""\n'
             '    onNetStartChanged: if (netStart !== "") lastStarted = "net"\n'
             '    readonly property bool sonyPlaying: playback.sonyName === "stat_notify_audio_track_play.png"\n'
             '    onSonyPlayingChanged: if (sonyPlaying) lastStarted = "sony"\n'
             '    readonly property string netFormat: netShown ? netTop.format : ""\n'
             '    readonly property bool netHiRes: netShown && netTop.hiRes\n')
    t = once(t, '        statusModel: cluster.statusModel\n        imagePath: cluster.imagePath\n    }\n',
             '        statusModel: cluster.statusModel\n        imagePath: cluster.imagePath\n'
             '        overrideName: cluster.netShown ? (netTop.playing ? "stat_notify_audio_track_play.png" : "stat_notify_audio_track_pause.png") : ""\n    }\n')
    # While a card is emulated, its mark replaces Sony's NFC mark
    t = once(t, '                imageWidth: 30\n                inkRect: Qt.rect(5, 4, 20, 20)\n',
             '                imageWidth: nfcTop.emulating ? 31 : 30\n'
             '                imageHeight: nfcTop.emulating ? 22 : 28\n'
             '                inkRect: nfcTop.emulating ? Qt.rect(0, 0, 31, 22) : Qt.rect(5, 4, 20, 20)   // (the mark at its own size)\n')
    t = once(t, '                source: enabledIcon ? cluster.imagePath + "stat_sys_nfc.png" : ""\n',
             '                source: !enabledIcon ? "" : nfcTop.emulating ? Qt.resolvedUrl("../nfc/images/stat_card_emu.png")\n'
             '                        : cluster.imagePath + "stat_sys_nfc.png"\n')
    t = once(t, '                        : cluster.imagePath + "stat_sys_nfc.png"\n            }\n        }\n',
             '                        : cluster.imagePath + "stat_sys_nfc.png"\n            }\n        }\n'
             '        // NW-ZX300 port: Sony\'s Wi-Fi strength icon while Wi-Fi is connected.\n'
             '        WifiGlyph {\n'
             '            id: wifiGlyph\n'
             '            imagePath: cluster.imagePath\n'
             '            pollActive: cluster.visible && netTop.screenLit\n'
             '            onEnabledIconChanged: wirelessRefresh.restart()\n'
             '        }\n')
    # Sony's processing mark after the Wi-Fi mark (ActivityMark.qml)
    t = once(t, '            onEnabledIconChanged: wirelessRefresh.restart()\n        }\n    }\n',
             '            onEnabledIconChanged: wirelessRefresh.restart()\n        }\n    }\n'
             '    ActivityMark { statusModel: cluster.statusModel; net: netTop; imagePath: cluster.imagePath; pollActive: cluster.visible && netTop.screenLit }\n')
    write('RightCluster.json', before, t, 'NW-ZX300: the network player\'s play state and format while it is active; the top bar shows Sony\'s volume mark (ic_volumebar_volume_mark.png, at high gain ic_volumebar_input_balance_high.png; 25% larger, cropped to its ink) instead of the speaker glyph, as Sony\'s status bar does; while Wi-Fi is connected, Sony\'s Wi-Fi strength icon (WifiGlyph.qml) beside Bluetooth; 6 px spacing and 2 px volume padding. r41: only the visible top bar polls the network player and Wi-Fi state; the bar shows the source that last started playing (netplayd\'s owner, else the network player starting or Sony\'s own play icon), paused or not. r42: Sony\'s processing mark (ui/topbar/ActivityMark.qml) right after the Wi-Fi mark: the library being updated, the network player waiting for the network or downloading songs. r43: while a card is emulated, the card emulator\'s mark (ui/nfc/images/stat_card_emu.png) in Sony\'s NFC mark\'s place.')
    # Sony's processing mark moves from its status row (0x5e7b36) to our cluster
    before = v151(6191926)
    t = once(before, '/^stat_sys_battery_[a-z0-9_]+\\.png$/.test(movedName))', '/^stat_sys_(battery_[a-z0-9_]+|processing_anim[0-9])\\.png$/.test(movedName))')
    write('5e7b36-status-row.json', before, t,
          'NW-ZX300 r42: Sony\'s processing mark (stat_sys_processing_anim1-8.png, the library being updated) is not drawn at the left of Sony\'s status row while the compact cluster is active: the cluster draws it right after the Wi-Fi mark (ui/topbar/ActivityMark.qml).')

    ########
    # Home #
    ########
    # Library grid (0x5f7d91) and Home (0x633519) load our ui/net pages
    before = v151(6258065)
    t = once(before, 'property int icon_image_top_margin: 0\n', 'property int icon_image_top_margin: 0\nproperty int extraCount: 0\nproperty int baseCount: 0\n')
    t = once(t, 'p.iconCount = base.list.count();\n', 'p.iconCount = (base.baseCount = base.list.count()) + base.extraCount;\n')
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
    # Network tiles move like Sony's (long press, drag and drop)
    pm = 'pmTiles.item ? pmTiles.item.'
    slide = 'Behavior on %s { enabled: base.iconAnimation; NumberAnimation { duration: base.icon_move_duration } }\n'
    t = once(t, 'delegate: Item {\nid: main\n',
             'delegate: Item {\nid: main\nproperty int pmS: ' + pm + 'slotOf(index) : index\n'
             'transform: Translate {\nx: (main.pmS % 2 - index % 2) * base.cellWidth\n'
             'y: (Math.floor(main.pmS / 2) - Math.floor(index / 2)) * base.cellHeight\n' + slide % 'x' + slide % 'y' + '}\n')
    t = once(t, 'leftMargin: ((index % 2) == 0)', 'leftMargin: ((main.pmS % 2) == 0)')
    t = once(t, 'property bool resnap: false\n',
             'property bool resnap: false\nproperty QtObject list: QtObject { function get(i) { return ' + pm + 'get(i) : base.list.get(i) } }\n')
    t = once(t, 'touchAt(index)\n', pm + 'touch(index) : touchAt(index)\n')
    t = once(t, 'if (iconMoved) {\niconMoveEnd()\n', 'if (iconMoved) {\n' + pm + 'moveEnd() : iconMoveEnd()\n')
    t = once(t, 'iconMove(newIndex, newIndex = index)\n', pm + 'move(newIndex, newIndex = index) : iconMove(newIndex, newIndex = index)\n')
    t = once(t, 'return items.children[pageIndex].indexAt(', 'return ' + pm + 'at(x - base.width * pageIndex, y) : items.children[pageIndex].indexAt(')
    lines = t.splitlines(keepends=True)
    assert lines[-1].strip() == '}', lines[-1]
    write('5f7d91-net-tiles.json', before, ''.join(lines[:-1]) + NET_TILES_HOOK + lines[-1],
          'NW-ZX300: the Home library grid counts two network-player tiles (YouTube Music, DLNA) after Sony\'s and loads ui/net/LibraryTiles.qml to draw them. r41: the page snap eases out (OutCubic) over a time scaled with the distance left (at most 200 ms, snap-backs short); a press stops a running snap where it is, so a second swipe does not jump back, and does not switch back a page; the snap resumes when the press ends without a drag. r42: the network tiles move like Sony\'s (long press, drag, drop): Sony\'s touch handling works in the cells on screen and asks LibraryTiles.qml what is in each; Sony\'s tiles are shifted to the cells the network tiles leave them, and Sony\'s own move, save and tap signals carry Sony\'s row numbers.')

    # Screen swipe (FrameWork, 0x611889): OutCubic, 140-200 ms
    before = v151(6363273)
    t = once(before, 'id:scrollXAnim\ntarget:gridArea\neasing.type:Easing.OutCirc\n', 'id:scrollXAnim\ntarget:gridArea\neasing.type:Easing.OutCubic\n')
    t = once(t, 'id:scrollYAnim\ntarget:gridArea\neasing.type:Easing.OutCirc\n', 'id:scrollYAnim\ntarget:gridArea\neasing.type:Easing.OutCubic\n')
    t = once(t, 'var dur = Math.abs(gridArea.x - targetX)/ 3.1\n',
             'var d = Math.abs(gridArea.x - targetX); var dur = d < 2 ? 1 : Math.max(Math.min(140, d * 1.5), Math.min(200, d / 2.0))\n')
    t = once(t, 'var dur = Math.abs(gridArea.y - targetY)/ 3.9\n',
             'var d = Math.abs(gridArea.y - targetY); var dur = d < 2 ? 1 : Math.max(Math.min(140, d * 1.5), Math.min(200, d / 2.5))\n')
    # Power menu (ui/net/PowerMenu.qml) replaces the Power off? dialog
    t = once(t, 'Loader{\nanchors.fill:parent\nid:loader\nsource:"qrc:/framework/Dialog.qml"\nenabled:true\nvisible:true\n}\n',
             'Loader{\nanchors.fill:parent\nid:loader\nsource:"qrc:/framework/Dialog.qml"\nenabled:true\nvisible:true\n}\n' + POWER_MENU_HOOK)
    write('611889-swipe.json', before, t,
          'NW-ZX300 r41: Sony\'s screen swipes finish with OutCubic instead of OutCirc, over a time scaled with the distance left (140 ms floor above ~93 px, 200 ms at most); moves under 2 px still end at once. r42: Sony\'s main window loads the power menu (ui/net/PowerMenu.qml) over its dialog layer, so it works on every screen. r50: that Loader is pmPower (the options of Sony\'s player call its lookUpLyrics()).')
    before = sony(6501657, False)
    lines = drop_comment_lines(before).splitlines(keepends=True)
    assert lines[-1].strip() == '}', lines[-1]
    write('633519-net-home.json', before, ''.join(lines[:-1]) + NET_HOME_HOOK + lines[-1],
          'NW-ZX300: Home loads the network player (ui/net/NetHome.qml), opens its pages from the library tiles, and passes Sony\'s back key to them; whole-line comments removed to fit the slot.')

    ########
    # DSEE #
    ########
    # If DSEE Ultimate is on, then Sound Settings and DSEE HX page follow
    before = sony(6745600)
    t = drop_comment_lines(before)
    t = once(t, 'title: qsTr("020102") + viewstyle.empty_string\n',
             'title: pmDsee.item && pmDsee.item.on ? "DSEE Ultimate\u2122" : qsTr("020102") + viewstyle.empty_string\n')
    t = once(t, 'description: hasFeatureVpt ? dispEnableText(dsee_hx_enabled) : dispTypeText(dsee_hx_enabled, dsee_hx_type)\n',
             'description: pmBt.item && pmBt.item.bluetooth ? pmBt.item.notSupported : hasFeatureVpt || pmDsee.item && pmDsee.item.on ? dispEnableText(dsee_hx_enabled) : dispTypeText(dsee_hx_enabled, dsee_hx_type)\n'
             'enabled: !(pmBt.item && pmBt.item.bluetooth)\n')
    # On Bluetooth (ui/dsee/BtState.qml) DSEE and DC Phase rows disabled (Sony runs neither there)
    t = once(t, 'description: hasFeatureVpt ? dispEnableText(dc_phase_enabled) : dispTypeText(dc_phase_enabled, dc_phase_type)\n',
             'description: pmBt.item && pmBt.item.bluetooth ? pmBt.item.notSupported : hasFeatureVpt ? dispEnableText(dc_phase_enabled) : dispTypeText(dc_phase_enabled, dc_phase_type)\n'
             'enabled: !(pmBt.item && pmBt.item.bluetooth)\n')
    write('66ee00-dsee-list.json', before, with_line(t, DSEE_LIST_STATE + BT_LIST_STATE),
          'NW-ZX300: with DSEE Ultimate on (ui/dsee/DseeState.qml), Sound Settings names the DSEE HX row DSEE Ultimate and shows On/Off without the type (r36); on Bluetooth the DSEE and DC Phase rows are disabled and say they are not supported (ui/dsee/BtState.qml, r40); comments removed to fit the slot.')
    before = sony(6785974)
    write('678bb6-dsee-page.json', before, with_line(drop_inline_comments(before), DSEE_PAGE_HOOK),
          'NW-ZX300: with DSEE Ultimate on, the DSEE HX page is titled DSEE Ultimate, shows Sony\'s DSEE AI picture and has no type selection (ui/dsee/DseePage.qml, r36); on Bluetooth its switch is off and it says DSEE is not available (r40); comments removed to fit the slot.')
    # DC Phase Linearizer page (0x671aa1): on Bluetooth, off and marked unavailable (BtUnavailable.qml)
    before = sony(6757025)
    write('671aa1-dc-phase-page.json', before, with_line(drop_inline_comments(before), DCPHASE_PAGE_HOOK),
          'NW-ZX300: on Bluetooth the DC Phase Linearizer page\'s switch is off and it says the feature is not available (ui/dsee/BtUnavailable.qml, r40); comments removed to fit the slot.')
    # Source Direct / ClearAudio+ message (0x670eb3) centred like the Bluetooth panel's
    before = sony(0x670eb3)
    write('670eb3-src-direct-dialog.json', before, once(before, 'horizontalAlignment: Text.AlignLeft\n', 'horizontalAlignment: Text.AlignHCenter\n'),
          'NW-ZX300 r40: the Source Direct / ClearAudio+ message on the sound settings pages is centred, as the Bluetooth panel\'s.')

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
        t = once(before, old, new)
        desc = f'NW-ZX300: v1.5.1\'s {what} in Sony\'s language (AudioPathLabels.js tr(), ui/i18n, r36).'
        if off == 0x60eaae:
            t, more = lyrics_menu(t)
            desc += more
        write(name, before, t, desc)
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
        fit = off == 0x65ba26       # fits above the 72 px navigation bar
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
