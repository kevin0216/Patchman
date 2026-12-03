"""Regenerate every NW-ZX300 hash pin from this tree.

    python3 source/tools/pin-zx300.py Patchman_NW-A55.zip --zx500-dsee DIR --cassette-art DIR [--check] [--no-build]

Run it after anything under targets/nw-zx300/ui, bin or patches changes (a QML fix,
a rebuilt binary, new make-patches.py output). From the files as they are now it
rewrites:

  * overlay.json: player.output_sha256, members[*].output_sha256,
    new_members[*].sha256, bundle_sha256 and bundle_size;
  * install.sh: the `for member in` list, every `hash_is "$TMP/files/NAME"` pin
    (a missing one is added after the previous member's), the three `head -c`
    bundle sizes, the bundle hash, the extraction probe, and the space floors
    (raised, never lowered, to the payload plus v1.5.1's own headroom);
  * install.sh and remove.sh: the new player, launcher and DSEE shim first in
    known_player / known_launcher / known_dsee, and (r41) the new hagodaemon
    wrapper, PEQ shim, profile and UI helper first in known_wrapper (both
    scripts) and known_shim / known_profile / known_ui_helper (install.sh), the
    checks that recognise an installed Patchman. The hashes they replace (the
    previous pin and the v1.5.1 member) stay listed, so the new package installs
    over the previous one and over v1.5.1;
  * install.sh and remove.sh: WRAPPER_SHA and BUILD_ID, copied from the boot
    guard this package installs (payload 'guard', patches/boot-guard.json). The
    guard must pin the payload's wrapper, shim and profile: after rebuilding one,
    run targets/nw-zx300/make-patches.py first (this tool stops and says so).

Every output is computed by tools/build-zx300.py's own code (apply_overlay,
write_bundle, new_infos); nothing is copied by hand. A new member's overlay
entry, put line and folder are written by hand; tools/check-zx300-members.py
checks them. The result is then built into a temporary folder with
build-zx300.py, whose PASS lines are the gate. --check only reports what would
change (exit 1 if anything). Nothing here touches a device.
"""
import argparse, importlib.util, io, json, pathlib, re, subprocess, sys, tarfile, tempfile, zipfile

sys.dont_write_bytecode = True
HERE = pathlib.Path(__file__).resolve().parent.parent   # source/
PORT = HERE / 'targets/nw-zx300'
spec = importlib.util.spec_from_file_location('build_zx300', HERE / 'tools/build-zx300.py')
bz = importlib.util.module_from_spec(spec)
spec.loader.exec_module(bz)
SHA, check = bz.SHA, bz.check
KIB = lambda n: (n + 1023) // 1024
# Shell functions that recognise an installed file, and the payload member each must accept: the
# current build first, the hashes it replaces kept after it. remove.sh has the first four.
KNOWN = {'known_player': 'player', 'known_launcher': 'launcher', 'known_dsee': 'dsee', 'known_wrapper': 'wrapper',
         'known_shim': 'shim', 'known_profile': 'profile', 'known_ui_helper': 'ui-helper'}
IN_REMOVE = ('known_player', 'known_launcher', 'known_dsee', 'known_wrapper')


def upstream(zip_path):
    """The v1.5.1 payload: tar headers and member bytes, verified as build-zx300.py does."""
    target = json.loads((PORT / 'target.json').read_text())
    manifest = json.loads((HERE / 'release-manifest.json').read_text())
    raw = pathlib.Path(zip_path).read_bytes()
    check(SHA(raw) == target['upstream']['zip_sha256'], f'{zip_path} is not the v1.5.1 release ZIP')
    upg = zipfile.ZipFile(io.BytesIO(raw)).read(target['upstream']['folder'] + '/Install/Data/Device/NW_WM_FW.UPG')
    bundle = bz.read_upg(upg)[2][:int(manifest['values']['BUNDLE_SIZE'])]
    check(SHA(bundle) == manifest['values']['BUNDLE_SHA'], 'upstream bundle checksum')
    tar = tarfile.open(fileobj=io.BytesIO(bundle), mode='r:gz')
    infos = tar.getmembers()
    return manifest['values'], bundle, infos, {m.name: tar.extractfile(m).read() for m in infos}


def function_block(text, name):
    m = re.search(r'^%s\(\) \{\n(.*?)^\}\n' % name, text, re.M | re.S)
    check(m, f'no {name}() in script')
    return m


def known(text, name, current, previous):
    """CURRENT first in shell function NAME; PREVIOUS (the hashes it replaces, in order) kept after it."""
    m = function_block(text, name)
    body = m.group(1)
    line = lambda h: f'  hash_is "$1" "{h}" && return 0\n'
    if not body.startswith(line(current)):
        body = line(current) + body
    for prev in reversed([p for p in previous if p and p != current]):
        if f'"{prev}"' not in body:
            first, rest = body.split('\n', 1)
            body = first + '\n' + line(prev) + rest
    return text[:m.start(1)] + body + text[m.end(1):]


def guard_pins(guard, payload):
    """WRAPPER_SHA and BUILD_ID of the boot guard the package installs, after checking it pins the payload."""
    text = guard.decode()
    def get(pattern, what):
        m = re.search(pattern, text, re.M)
        check(m, f'boot guard: no {what} line')
        return m.group(1)
    pins = {'wrapper': get(r'^WRAPPER_SHA=([0-9a-f]{64})$', 'WRAPPER_SHA'),
            'shim': get(r'''^hash_is "\$ROOT/libsony_peq\.so" '([0-9a-f]{64})' \|\| rollback shim-checksum$''', 'shim'),
            'profile': get(r'''^hash_is "\$ROOT/sony-peq-profile" '([0-9a-f]{64})' \|\| rollback reader-checksum$''', 'profile')}
    for name, pinned in pins.items():
        check(pinned == SHA(payload[name]), f'the boot guard pins {name} {pinned[:12]}…, the payload ships '
              f'{SHA(payload[name])[:12]}…: run targets/nw-zx300/make-patches.py first')
    return pins['wrapper'], get(r'^BUILD_ID=([0-9a-f]{64})$', 'BUILD_ID')


def script_values(text, values):
    """Each NAME=<sha256> line (WRAPPER_SHA, BUILD_ID) set to VALUES[NAME]; exactly one of each."""
    for name, value in values.items():
        text, count = re.subn(r'^%s=[0-9a-f]{64}$' % name, f'{name}={value}', text, flags=re.M)
        check(count == 1, f'{count} {name}= lines, expected 1')
    return text


def pins(text, order, payload):
    """Every payload pinned once with its current hash, in the existing order; stale pins dropped."""
    pin = re.compile(r'^hash_is "\$TMP/files/([A-Za-z0-9._-]+)" "[0-9a-f]{64}" \|\| fail "Payload checksum: \1"$')
    line = lambda n: f'hash_is "$TMP/files/{n}" "{SHA(payload[n])}" || fail "Payload checksum: {n}"'
    lines, seen = [], []
    for l in text.split('\n'):
        m = pin.match(l)
        if m and m.group(1) not in payload:
            continue
        if m:
            seen.append(m.group(1))
            l = line(m.group(1))
        lines.append(l)
    check(seen, 'install.sh has no payload pins')
    for i, name in enumerate(order):
        if name in seen:
            continue
        after = next((p for p in reversed(order[:i]) if p in seen), seen[-1])
        at = lines.index(line(after)) + 1
        lines.insert(at, line(name))
        seen.append(name)
    return '\n'.join(lines)


def install_pins(text, order, payload, bundle, floors):
    names = re.search(r'^(\s*for member in )(.*?)(; do)$', text, re.M)
    check(names, 'install.sh member loop')
    keep = [n for n in names.group(2).split() if n in payload]
    keep += [n for n in order if n not in keep]
    text = text[:names.start(2)] + ' '.join(keep) + text[names.end(2):]
    text, count = re.subn(r'head -c \d+ "\$ARCHIVE_STAGE/bundle\.raw"', f'head -c {len(bundle)} "$ARCHIVE_STAGE/bundle.raw"', text)
    check(count == 3, f'install.sh: {count} bundle head -c pins, expected 3')  # r41: checksum, probe, one-pass unpack
    text, count = re.subn(r"""(\[ "\$BUNDLE_HASH" = ')[0-9a-f]{64}(' \])""", lambda m: m.group(1) + SHA(bundle) + m.group(2), text)
    check(count == 1, 'install.sh bundle hash pin')
    probe = re.search(r"""tar -xzOf - (\S+) > "\$ARCHIVE_STAGE/probe".*\n\s*hash_is "\$ARCHIVE_STAGE/probe" '([0-9a-f]{64})'""", text)
    check(probe and probe.group(1) in payload, 'install.sh extraction probe')
    text = text[:probe.start(2)] + SHA(payload[probe.group(1)]) + text[probe.end(2):]
    for pattern, floor in floors:
        m = re.search(pattern, text, re.M)
        check(m, f'install.sh space pin {pattern}')
        text = text[:m.start(1)] + str(max(int(m.group(1)), floor)) + text[m.end(1):]
    return pins(text, order, payload)


def main():
    ap = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    ap.add_argument('upstream_zip')
    ap.add_argument('--zx500-dsee', required=True, help='folder written by tools/zx500-dsee.py')
    ap.add_argument('--cassette-art', required=True, help='folder written by tools/cassette-art.py (r45)')
    ap.add_argument('--check', action='store_true', help='report stale pins, change nothing')
    ap.add_argument('--no-build', action='store_true', help='skip the build-zx300.py run')
    a = ap.parse_args()

    values, up_bundle, infos, members = upstream(a.upstream_zip)
    overlay_path = PORT / 'overlay.json'
    overlay = json.loads(overlay_path.read_text())
    # What each payload was pinned to before this run, and (members, player) its v1.5.1 hash: kept as known.
    replaced = {'player': [overlay['player']['output_sha256'], overlay['player']['input_sha256']]}
    replaced.update({name: [m['output_sha256'], m['input_sha256']] for name, m in overlay['members'].items()})
    replaced.update({n['name']: [n['sha256']] for n in overlay['new_members']})
    payload = bz.apply_overlay(members, overlay, a.zx500_dsee, verify=False, cassette=a.cassette_art)
    overlay['player']['output_sha256'] = SHA(payload['player'])
    for name, m in overlay['members'].items():
        m['output_sha256'] = SHA(payload[name])
    for n in overlay['new_members']:
        n['sha256'] = SHA(payload[n['name']])
    order = [i.name for i in infos] + [n['name'] for n in overlay['new_members']]
    bundle = bz.write_bundle(infos + bz.new_infos(overlay), payload)
    overlay['bundle_sha256'], overlay['bundle_size'] = SHA(bundle), len(bundle)

    # Space: never below the payload plus the headroom v1.5.1 itself left (its release values).
    total, up_total = KIB(sum(map(len, payload.values()))), KIB(sum(map(len, members.values())))
    floors = [(r'^require_space /system (\d+)$', total + int(values['SYSTEM_KIB']) - up_total),
              (r'^require_space /contents (\d+)$', KIB(len(bundle)) + int(values['CONTENTS_KIB']) - KIB(len(up_bundle))),
              (r'"\$CONTENTS_FREE" -ge (\d+) \]', total + int(values['FILES_KIB']) - up_total),
              (r'^\s+require_space /data (\d+)$', total + int(values['DATA_FALLBACK_KIB']) - up_total)]

    current = {func: (SHA(payload[name]), replaced[name]) for func, name in KNOWN.items()}
    wrapper_sha, build_id = guard_pins(payload['guard'], payload)
    targets = json.loads((PORT / 'target.json').read_text())['scripts']
    changed = []
    new_overlay = json.dumps(overlay, indent=2, ensure_ascii=False) + '\n'
    if new_overlay != overlay_path.read_text():
        changed.append((overlay_path, new_overlay))
    for script in ('Install', 'Remove'):
        path = HERE / targets[script]
        text = path.read_text()
        new = install_pins(text, order, payload, bundle, floors) if script == 'Install' else text
        for func, (cur, prev) in current.items():
            if script == 'Install' or func in IN_REMOVE:
                new = known(new, func, cur, prev)
        new = script_values(new, {'WRAPPER_SHA': wrapper_sha, 'BUILD_ID': build_id})
        if new != text:
            changed.append((path, new))

    print(f'bundle {len(bundle)} bytes sha256={SHA(bundle)}; player {SHA(payload["player"])}; {len(payload)} payloads')
    for path, text in changed:
        print(('stale: ' if a.check else 'pinned: ') + str(path.relative_to(HERE)))
        if not a.check:
            path.write_text(text)
    if a.check:
        sys.exit(1 if changed else 0)
    if not changed:
        print('every pin was already current')
    if a.no_build:
        return
    sys.stdout.flush()   # keep our lines before the build's
    with tempfile.TemporaryDirectory() as out:
        r = subprocess.run([sys.executable, '-I', str(HERE / 'tools/build-zx300.py'), a.upstream_zip, out,
                            '--zx500-dsee', a.zx500_dsee, '--cassette-art', a.cassette_art])
    check(r.returncode == 0, 'build-zx300.py did not pass with the new pins')


if __name__ == '__main__':
    main()
