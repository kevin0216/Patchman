#!/bin/sh
# ZX300 preflight host tests (installer guards and the host suites)
set -eu
HERE="$(cd "$(dirname "$0")/.." && pwd)"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/zx300-preflight.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
PASS=0
ok() { PASS=$((PASS + 1)); echo "ok - $*"; }
die() { echo "not ok - $*"; exit 1; }

# ================================================================================================= #
#   Preflight Block

# Busybox stand-in for the block's commands
cat > "$WORK/bb" <<'SH'
#!/bin/sh
cmd=$1; shift
case "$cmd" in
    sha256sum) if command -v sha256sum >/dev/null 2>&1; then sha256sum "$@"; else shasum -a 256 "$@"; fi ;;
    *) "$cmd" "$@" ;;
esac
SH
chmod 755 "$WORK/bb"
sha() { "$WORK/bb" sha256sum "$1" | cut -d' ' -f1; }

block() { sed -n '/^# BEGIN ZX300 PREFLIGHT$/,/^# END ZX300 PREFLIGHT$/p' "$1"; }
for script in install remove; do
    block "$HERE/targets/nw-zx300/$script.sh" > "$WORK/$script-block.sh"
    grep -q '^zx300_preflight() {$' "$WORK/$script-block.sh" || die "$script.sh has no ZX300 PREFLIGHT block"
done

# Fake players (one per known build)
printf 'walkman-one base player\n' > "$WORK/base"
printf 'base + wampy cue byte\n' > "$WORK/cue"
printf 'npaudio player\n' > "$WORK/np"
printf 'something else\n' > "$WORK/other"
: > "$WORK/marker"

run_preflight() { # SCRIPT MARKER W1 ACTIVE -> state word
    BB="$WORK/bb" sh -c '
        hash_is() { [ "$("$BB" sha256sum "$1" 2>/dev/null | cut -d" " -f1)" = "$2" ]; }
        . "$1"
        PLAYER_BASE=$5 PLAYER_WAMPY_CUE=$6 PLAYER_NPAUDIO=$7
        zx300_preflight "$2" "$3" "$4" || :
    ' sh "$WORK/$1-block.sh" "$2" "$3" "$4" "$(sha "$WORK/base")" "$(sha "$WORK/cue")" "$(sha "$WORK/np")"
}
expect() { # SCRIPT MARKER W1 ACTIVE EXPECTED
    got="$(run_preflight "$1" "$2" "$3" "$4")"
    [ "$got" = "$5" ] || die "$1: marker=$(basename "$2") w1=$(basename "$3") active=$(basename "$4"): got '$got', want '$5'"
    ok "$1: $(basename "$4") with w1=$(basename "$3") -> $5"
}
for s in install remove; do
    expect $s "$WORK/marker" "$WORK/base" "$WORK/base" native
    expect $s "$WORK/marker" "$WORK/base" "$WORK/cue" wampy-cue
    expect $s "$WORK/marker" "$WORK/base" "$WORK/np" npaudio
    expect $s "$WORK/marker" "$WORK/base" "$WORK/other" unknown-active-player
    expect $s "$WORK/marker" "$WORK/other" "$WORK/base" unsupported-walkman-one
    expect $s "$WORK/no-marker" "$WORK/base" "$WORK/base" not-zx300
done

# Installer decision per state
sed -n '/^ZX300_STATE=/,/^esac$/p' "$HERE/targets/nw-zx300/install.sh" | sed '1d' > "$WORK/decide.sh"
grep -q '^case "\$ZX300_STATE" in$' "$WORK/decide.sh" || die "installer decision block not found"
decide() {
    ZX300_STATE=$1 sh -c 'fail() { echo "FAIL: $*"; exit 0; }; . "$1"; echo PROCEED' sh "$WORK/decide.sh"
}
for state in native wampy-cue; do
    [ "$(decide $state | tail -1)" = PROCEED ] || die "installer should proceed for $state"
    ok "installer proceeds for $state"
done
for pair in 'not-zx300:only for the NW-ZX300' 'npaudio:NP=0' 'unsupported-walkman-one:Unsupported Walkman One player' 'unknown-active-player:Unsupported Walkman One player'; do
    state=${pair%%:*} msg=${pair#*:}
    out="$(decide "$state" | tail -1)"
    case "$out" in "FAIL: "*"$msg"*) ok "installer refuses $state" ;; *) die "installer $state: $out" ;; esac
done

# Remover works without the marker if the player is native
grep -q 'WARN: Walkman One for ZX300 marker not found' "$HERE/targets/nw-zx300/remove.sh" || die "remover marker warning missing"
grep -q 'hash_is "\$BIN/HgrmMediaPlayerApp" "\$PLAYER_BASE" || hash_is "\$BIN/HgrmMediaPlayerApp" "\$PLAYER_WAMPY_CUE"' \
    "$HERE/targets/nw-zx300/remove.sh" || die "remover player check must accept base and Wampy CUE players"
ok "remover accepts base or Wampy CUE player and only warns on a missing marker"

for f in "$HERE"/targets/nw-zx300/*.sh; do sh -n "$f"; done
ok "shell syntax"

# ================================================================================================= #
#   Overlay and Members

# Patches and sources rebuild the pinned files
python3 -I -B - "$HERE" <<'PY' || die "overlay.json, patches and script pins disagree"
import hashlib, json, os, pathlib, sys
here = pathlib.Path(sys.argv[1]); SHA = lambda b: hashlib.sha256(b).hexdigest()
ov = json.loads((here / 'targets/nw-zx300/overlay.json').read_text())
install = (here / 'targets/nw-zx300/install.sh').read_text()
remove = (here / 'targets/nw-zx300/remove.sh').read_text()
manifest = json.loads((here / 'release-manifest.json').read_text())
released = {f['name']: f['sha256'] for f in manifest['files']}
in_tree = {'topbar-playbackglyph': 'src/ui/topbar/PlaybackGlyph.qml', 'topbar-rightcluster': 'src/ui/topbar/RightCluster.qml'}
def apply(text, edit):
    lines = text.splitlines(keepends=True)
    for e in reversed(edit['edits']):
        lines[e['start']:e['start'] + e['delete']] = e['insert']
    return ''.join(lines)
for name, m in ov['members'].items():
    assert m['input_sha256'] == released[name], name + ' must start from the v1.5.1 payload'
    if 'patch' in m:
        edit = json.loads((here / m['patch']).read_text())
        assert edit['before_sha256'] == m['input_sha256'] and edit['after_sha256'] == m['output_sha256'], name
        if name in in_tree:
            text = (here / in_tree[name]).read_text()
            assert SHA(text.encode()) == m['input_sha256'] and SHA(apply(text, edit).encode()) == m['output_sha256'], name
    else:
        assert SHA((here / m['source']).read_bytes()) == m['output_sha256'], name
    assert f'hash_is "$TMP/files/{name}" "{m["output_sha256"]}"' in install, name
loop = [l for l in install.splitlines() if l.strip().startswith('for member in ')][0]
loop = loop.split(' in ', 1)[1].replace('; do', ' ').split()
zx500 = os.environ.get('ZX500_DSEE')   # Sony's ZX500 files (tools/zx500-dsee.py) are never in the tree
cassette = os.environ.get('CASSETTE_ART')
for n in ov.get('new_members', []):
    if n['source'].startswith('$ZX500/'):
        if zx500:
            assert SHA((pathlib.Path(zx500) / n['source'][7:]).read_bytes()) == n['sha256'], n['name']
    elif n['source'].startswith('$CASSETTE/'):   # Wampy's tapes and reels, never in the tree
        if cassette:
            assert SHA((pathlib.Path(cassette) / n['source'][10:]).read_bytes()) == n['sha256'], n['name']
    else:
        assert SHA((here / n['source']).read_bytes()) == n['sha256'], n['name']
    assert f'hash_is "$TMP/files/{n["name"]}" "{n["sha256"]}"' in install, n['name']
    assert n['name'] in loop, n['name'] + ' missing from the member list'
    assert f'put "$TMP/files/{n["name"]}" "{n["destination"]}" {n["mode"]}' in install, n['name'] + ' not staged'
status_bar = json.loads((here / 'patches/qml/5fefd6.json').read_text())['after_sha256']
for r in ov['player']['resources']:
    edit = json.loads((here / r['patch']).read_text())
    if r['offset'] == 6287318:
        assert edit['before_sha256'] == status_bar, 'status-bar patch must build on the v1.5.1 edit'
p = ov['player']
assert f'hash_is "$TMP/files/player" "{p["output_sha256"]}"' in install
for text in (install, remove):
    assert f'hash_is "$1" "{p["output_sha256"]}"' in text and f'hash_is "$1" "{p["input_sha256"]}"' in text, 'known_player'
assert install.count(f'head -c {ov["bundle_size"]} ') == 3 and f"'{ov['bundle_sha256']}'" in install
dsee = next(n['sha256'] for n in ov['new_members'] if n['name'] == 'dsee')
for text in (install, remove):
    assert f'known_dsee() {{\n  hash_is "$1" "{dsee}" && return 0' in text, 'known_dsee lacks the DSEE Ultimate shim'
PY
ok "overlay: patches and sources rebuild their pinned files; installer and remover pin the overlay player, bundle and files"

# install.sh's first cassette-skins.txt matches ui/cassette/Tapes.js
python3 -I -B - "$HERE" <<'PY' || die "install.sh's cassette-skins.txt differs from Tapes.js"
import pathlib, re, shlex, sys
here = pathlib.Path(sys.argv[1])
js = (here / 'targets/nw-zx300/ui/cassette/Tapes.js').read_text()
want = ["%s %s %s" % m for m in re.findall(r'\{ key: "(\w+)", label: "[^"]*", tape: "(\w+)", reel: "(\w+)" \}', js)]
assert len(want) == 9, want
line = [l for l in (here / 'targets/nw-zx300/install.sh').read_text().splitlines() if 'cassette-skins.txt" ||' in l and 'printf' in l]
assert len(line) == 1 and shlex.split(line[0].split('>')[0])[2:] == want, line
PY
ok "cassette: install.sh writes Wampy's tape for each format, as Tapes.js"
# Every ui/ and bin/ file ships once, as overlay.json says
python3 -I -B "$HERE/tools/check-zx300-members.py" ${ZX500_DSEE:+--zx500-dsee "$ZX500_DSEE"} ${CASSETTE_ART:+--cassette-art "$CASSETTE_ART"} > "$WORK/members.log" 2>&1 ||
    { cat "$WORK/members.log"; die "check-zx300-members"; }
ok "$(tail -1 "$WORK/members.log")"

# ================================================================================================= #
#   Host Suites

# wifid text handling (wifi_conf.h)
sh "$HERE/tests/zx300-wifid/run-tests.sh" > "$WORK/wifid-conf.log" 2>&1 || { cat "$WORK/wifid-conf.log"; die "zx300-wifid"; }
ok "$(tail -1 "$WORK/wifid-conf.log" | sed 's/^ok - //')"

# Zhuyin phrases (zhuyin_phrases.h)
sh "$HERE/tests/zx300-zhuyin/run-tests.sh" > "$WORK/zhuyin-phrases.log" 2>&1 || { cat "$WORK/zhuyin-phrases.log"; die "zx300-zhuyin"; }
ok "$(tail -1 "$WORK/zhuyin-phrases.log" | sed 's/^ok - //')"

# pmboost CPU floor on touch
sh "$HERE/tests/zx300-boost/run-tests.sh" > "$WORK/boost.log" 2>&1 || { cat "$WORK/boost.log"; die "zx300-boost"; }
ok "pmboost: $(grep -c '^ok ' "$WORK/boost.log") checks (touch, hold, lift, other floors, stop)"

# pmkeep starts helpers again
sh "$HERE/tests/zx300-keep/run-tests.sh" > "$WORK/keep.log" 2>&1 || { cat "$WORK/keep.log"; die "zx300-keep"; }
ok "pmkeep: $(grep -c '^ok ' "$WORK/keep.log") checks (start, restart, left alone, asked to end)"

# Card emulator (FeliCa engine, NfcService shim, pmnfc serve)
sh "$HERE/tests/zx300-nfc/run-tests.sh" > "$WORK/nfc.log" 2>&1 || { cat "$WORK/nfc.log"; die "zx300-nfc"; }
ok "card emulator: $(grep -c '^ok ' "$WORK/nfc.log") checks (engine, shim, pmnfc)"

# kernel-tune.sh on a fake sys/proc tree
sh -n "$HERE/targets/nw-zx300/bin/kernel-tune.sh"
sh "$HERE/tests/zx300-tune/run-tests.sh" > "$WORK/tune.log" 2>&1 || { cat "$WORK/tune.log"; die "zx300-tune"; }
ok "kernel settings: $(grep -c '^ok ' "$WORK/tune.log") checks (flash I/O, no zram, tune-off, no card)"

# pmsplash boot splash from the LOGO partition (skipped without it)
sh "$HERE/tests/zx300-splash/run-tests.sh" > "$WORK/splash.log" 2>&1 || { cat "$WORK/splash.log"; die "zx300-splash"; }
if grep -q '^SKIP' "$WORK/splash.log"; then
    ok "pmsplash: $(cat "$WORK/splash.log")"
else
    ok "pmsplash: $(grep -c '^ok ' "$WORK/splash.log") checks on Walkman One's LOGO partition"
fi

# ================================================================================================= #
#   QML Tests

# If qmltestrunner (Qt 5) is found, then run the QML tests
QMLTEST=""
for q in qmltestrunner /opt/homebrew/opt/qt@5/bin/qmltestrunner /usr/lib/qt5/bin/qmltestrunner; do
    if command -v "$q" >/dev/null 2>&1; then QMLTEST=$q; break; fi
done
if [ -n "$QMLTEST" ]; then
    for t in tst_listsearch tst_zhuyin tst_battery tst_btreceiver tst_listedges; do
        QML_XHR_ALLOW_FILE_READ=1 QML_XHR_ALLOW_FILE_WRITE=1 QT_QPA_PLATFORM=offscreen \
            "$QMLTEST" -input "$HERE/tests/zx300-qml/$t.qml" > "$WORK/$t.log" 2>&1 || { cat "$WORK/$t.log"; die "$t"; }
        ok "$t: $(grep '^Totals' "$WORK/$t.log" | cut -d, -f1-2)"
    done
    # DSEE Ultimate row, DSEE HX page and languages (ui/i18n)
    python3 -I -B "$HERE/tests/zx300-qml/prepare-dsee.py" "$WORK/dsee" >/dev/null
    QML_XHR_ALLOW_FILE_READ=1 QML_XHR_ALLOW_FILE_WRITE=1 QT_QPA_PLATFORM=offscreen \
        "$QMLTEST" -input "$WORK/dsee/tst_dsee.qml" > "$WORK/dsee.log" 2>&1 || { cat "$WORK/dsee.log"; die "tst_dsee"; }
    ok "tst_dsee: $(grep '^Totals' "$WORK/dsee.log" | cut -d, -f1-2)"
    # USB DAC screen and Direct Mode row
    python3 -I -B "$HERE/tests/zx300-qml/prepare-usbdac.py" "$WORK/usbdac" >/dev/null
    QML_XHR_ALLOW_FILE_READ=1 QML_XHR_ALLOW_FILE_WRITE=1 QT_QPA_PLATFORM=offscreen \
        "$QMLTEST" -input "$WORK/usbdac/tst_usbdac.qml" > "$WORK/usbdac.log" 2>&1 || { cat "$WORK/usbdac.log"; die "tst_usbdac"; }
    ok "tst_usbdac: $(grep '^Totals' "$WORK/usbdac.log" | cut -d, -f1-2)"
    # Settings > Device information (ui/info)
    python3 -I -B "$HERE/tests/zx300-qml/prepare-info.py" "$WORK/info" >/dev/null
    QT_QPA_PLATFORM=offscreen "$QMLTEST" -input "$WORK/info/tst_info.qml" > "$WORK/info.log" 2>&1 || { cat "$WORK/info.log"; die "tst_info"; }
    ok "tst_info: $(grep '^Totals' "$WORK/info.log" | cut -d, -f1-2)"
    # Wi-Fi settings, page, top-bar icon and battery FULL
    python3 -I -B "$HERE/tests/zx300-qml/prepare-wifi.py" "$WORK/wifi" >/dev/null
    QML_XHR_ALLOW_FILE_READ=1 QML_XHR_ALLOW_FILE_WRITE=1 QT_QPA_PLATFORM=offscreen \
        "$QMLTEST" -input "$WORK/wifi/tst_wifi.qml" > "$WORK/wifi.log" 2>&1 || { cat "$WORK/wifi.log"; die "tst_wifi"; }
    ok "tst_wifi: $(grep '^Totals' "$WORK/wifi.log" | cut -d, -f1-2)"
    # Card emulator page and Settings row (ui/nfc)
    python3 -I -B "$HERE/tests/zx300-qml/prepare-nfc.py" "$WORK/nfc" >/dev/null
    QML_XHR_ALLOW_FILE_READ=1 QML_XHR_ALLOW_FILE_WRITE=1 QT_QPA_PLATFORM=offscreen \
        "$QMLTEST" -input "$WORK/nfc/tst_nfc.qml" > "$WORK/nfcqml.log" 2>&1 || { cat "$WORK/nfcqml.log"; die "tst_nfc"; }
    ok "tst_nfc: $(grep '^Totals' "$WORK/nfcqml.log" | cut -d, -f1-2)"
    # Cassette screen and its Settings row (ui/cassette)
    python3 -I -B "$HERE/tests/zx300-qml/prepare-cassette.py" "$WORK/cassette" >/dev/null
    QML_XHR_ALLOW_FILE_READ=1 QML_XHR_ALLOW_FILE_WRITE=1 QT_QPA_PLATFORM=offscreen \
        "$QMLTEST" -input "$WORK/cassette/tst_cassette.qml" > "$WORK/cassette.log" 2>&1 || { cat "$WORK/cassette.log"; die "tst_cassette"; }
    ok "tst_cassette: $(grep '^Totals' "$WORK/cassette.log" | cut -d, -f1-2)"
    # Network player (Home tiles, YouTube Music, DLNA, hand-off)
    python3 -I -B "$HERE/tests/zx300-qml/prepare-net.py" "$WORK/net" >/dev/null
    QML_XHR_ALLOW_FILE_READ=1 QML_XHR_ALLOW_FILE_WRITE=1 QT_QPA_PLATFORM=offscreen \
        "$QMLTEST" -input "$WORK/net/tst_net.qml" > "$WORK/net.log" 2>&1 || { cat "$WORK/net.log"; die "tst_net"; }
    ok "tst_net: $(grep '^Totals' "$WORK/net.log" | cut -d, -f1-2)"
    # Timed lyrics (ui/lyrics), same fixture
    QML_XHR_ALLOW_FILE_READ=1 QML_XHR_ALLOW_FILE_WRITE=1 QT_QPA_PLATFORM=offscreen \
        "$QMLTEST" -input "$WORK/net/tst_lyrics.qml" > "$WORK/lyrics.log" 2>&1 || { cat "$WORK/lyrics.log"; die "tst_lyrics"; }
    ok "tst_lyrics: $(grep '^Totals' "$WORK/lyrics.log" | cut -d, -f1-2)"
    if [ $# -ge 1 ]; then
        python3 -I -B "$HERE/tests/zx300-qml/prepare-screens.py" "$1" "$WORK/screens" >/dev/null
        # Home tiles save their slots in the fixture's state/
        QML_XHR_ALLOW_FILE_READ=1 QML_XHR_ALLOW_FILE_WRITE=1 QT_QPA_PLATFORM=offscreen \
            "$QMLTEST" -input "$WORK/screens/tst_screens.qml" > "$WORK/screens.log" 2>&1 || { cat "$WORK/screens.log"; die "tst_screens"; }
        ok "tst_screens: $(grep '^Totals' "$WORK/screens.log" | cut -d, -f1-2)"
        # Sony's text popup and Text Input screen (keyboards, globe, Zhuyin)
        python3 -I -B "$HERE/tests/zx300-qml/prepare-keyboards.py" "$1" "$WORK/keyboards" >/dev/null
        QML_XHR_ALLOW_FILE_READ=1 QML_XHR_ALLOW_FILE_WRITE=1 QT_QPA_PLATFORM=offscreen \
            "$QMLTEST" -input "$WORK/keyboards/tst_keyboards.qml" > "$WORK/keyboards.log" 2>&1 || { cat "$WORK/keyboards.log"; die "tst_keyboards"; }
        ok "tst_keyboards: $(grep '^Totals' "$WORK/keyboards.log" | cut -d, -f1-2)"
        # Cover cache (ui/covers), second visit loads no covers
        python3 -I -B "$HERE/tests/zx300-qml/prepare-covers.py" "$1" "$WORK/covers" >/dev/null
        QML_XHR_ALLOW_FILE_READ=1 QML_XHR_ALLOW_FILE_WRITE=1 QT_QPA_PLATFORM=offscreen \
            "$QMLTEST" -input "$WORK/covers/tst_covers.qml" > "$WORK/covers.log" 2>&1 || { cat "$WORK/covers.log"; die "tst_covers"; }
        ok "tst_covers: $(grep '^Totals' "$WORK/covers.log" | cut -d, -f1-2)"
        # DSEE logo in the status bar (ui/topbar/DseeBadge.qml)
        python3 -I -B "$HERE/tests/zx300-qml/prepare-dsee-badge.py" "$1" "$WORK/dsee-badge" >/dev/null
        QML_XHR_ALLOW_FILE_READ=1 QML_XHR_ALLOW_FILE_WRITE=1 QT_QPA_PLATFORM=offscreen \
            "$QMLTEST" -input "$WORK/dsee-badge/tst_dsee_badge.qml" > "$WORK/dsee-badge.log" 2>&1 || { cat "$WORK/dsee-badge.log"; die "tst_dsee_badge"; }
        ok "tst_dsee_badge: $(grep '^Totals' "$WORK/dsee-badge.log" | cut -d, -f1-2)"
        # Status bar follows the last started source
        python3 -I -B "$HERE/tests/zx300-qml/prepare-topbar-source.py" "$WORK/topbar-source" >/dev/null
        QML_XHR_ALLOW_FILE_READ=1 QML_XHR_ALLOW_FILE_WRITE=1 QT_QPA_PLATFORM=offscreen \
            "$QMLTEST" -input "$WORK/topbar-source/tst_topbar_source.qml" > "$WORK/topbar-source.log" 2>&1 || { cat "$WORK/topbar-source.log"; die "tst_topbar_source"; }
        ok "tst_topbar_source: $(grep '^Totals' "$WORK/topbar-source.log" | cut -d, -f1-2)"
    fi
else
    echo "skip - Qt 5 qmltestrunner not found; QML tests not run"
fi

# ================================================================================================= #
#   macOS and Linux Installer

sh "$HERE/tests/test-nextman-sh.sh" > "$WORK/nextman-sh.log" 2>&1 || { cat "$WORK/nextman-sh.log"; die "nextman.sh"; }
ok "nextman.sh: $(grep -c '^ok ' "$WORK/nextman-sh.log") checks (install, uninstall, refusals)"

# ================================================================================================= #
#   Real Player

# Pinned hashes against the real Walkman One player (optional)
if [ $# -ge 1 ]; then
    . "$WORK/install-block.sh"
    [ "$(sha "$1")" = "$PLAYER_BASE" ] || die "PLAYER_BASE does not match $1"
    python3 -I - "$1" "$WORK/cue-real" <<'PY'
import sys
d = bytearray(open(sys.argv[1], 'rb').read())
assert d[2542992] == 1, 'unexpected byte at Wampy CUE offset'
d[2542992] = 0
open(sys.argv[2], 'wb').write(d)
PY
    [ "$(sha "$WORK/cue-real")" = "$PLAYER_WAMPY_CUE" ] || die "PLAYER_WAMPY_CUE does not match Wampy's patch of $1"
    ok "pinned PLAYER_BASE and PLAYER_WAMPY_CUE match the Walkman One for ZX300 player"
fi
echo "PASS $PASS ZX300 preflight checks"
