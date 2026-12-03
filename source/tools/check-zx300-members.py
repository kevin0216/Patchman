"""Check that every NW-ZX300 file under ui/ and bin/ ships, staged and pinned as overlay.json says.

    python3 source/tools/check-zx300-members.py [--zx500-dsee DIR] [--cassette-art DIR]

Needs no firmware; tools/build-zx300.py and tests/test-zx300-preflight.sh run it.
It lists every problem and exits 1 when:

  * a file under targets/nw-zx300/ui or bin (.DS_Store ignored) is no overlay
    member's source (new_members[*].source or members[*].source), or a source is
    missing or claimed twice;
  * a new member has no `put "$TMP/files/NAME" DEST MODE [OWNER]` in install.sh with
    its destination, mode and owner (0:0 unless overlay.json names one), or its
    folder is not made (mkdir -p) and opened (chmod 755) before that put;
  * a `hash_is "$TMP/files/NAME"` pin differs from what it pins: the source file
    for new members and source members (and the overlay's own sha256), the patch's
    after_sha256 for patched members, overlay.json for the player, the v1.5.1
    manifest for untouched payloads; or a payload has no pin, or two;
  * the `for member in` list is not exactly the payload;
  * install.sh or remove.sh does not accept the player, launcher and DSEE shim this
    tree builds, or the ones installed by hand on the owner's player (r39 + r40),
    in known_player / known_launcher / known_dsee (the build checks only known_player);
  * (r41) known_wrapper (both scripts) or known_shim / known_profile / known_ui_helper
    (install.sh) does not accept both the file this tree ships and the v1.5.1 one the
    player has; the boot guard (patches/boot-guard.json applied to src/runtime/boot-guard.sh)
    does not pin the wrapper, shim and profile this tree ships; or WRAPPER_SHA / BUILD_ID
    in install.sh and remove.sh differ from the guard's;
  * an install.sh or remove.sh echo names another revision than target.json.

The bundle hash and size need the upstream ZIP: tools/build-zx300.py checks them.
tools/pin-zx300.py regenerates every pin.
"""
import argparse, hashlib, json, pathlib, posixpath, re, sys

sys.dont_write_bytecode = True
HERE = pathlib.Path(__file__).resolve().parent.parent   # source/
PORT = HERE / 'targets/nw-zx300'
SHA = lambda b: hashlib.sha256(b).hexdigest()
# The player as the owner has it on 2026-11-30 (r39 and r40 installed file by file,
# device-sha256-r40.txt): the album-test player, sony-album-launch.sh, preload/SoundServiceFw.so.
INSTALLED = {'known_player': 'e690178755fd7a5dd1c51160cc66f3c19b62e4bb7bcf8eb7786a2259cb20c7f5',
             'known_launcher': '6a5ace3c0c23cf610244561ed58f54729c0004576b333b49edfcd7a39803f0f6',
             'known_dsee': '0248912bdddbdd1653f3709d290f2df882e26cc0c4e791eaeac5fa5d935b2b5d'}
PIN = re.compile(r'^hash_is "\$TMP/files/([A-Za-z0-9._-]+)" "([0-9a-f]{64})"', re.M)
PUT = re.compile(r'''^put "\$TMP/files/([A-Za-z0-9._-]+)" (?:"([^"]+)"|'([^']+)') (\d+)(?: (\d+:\d+))? \|\| fail ''')


def function_hashes(text, name):
    m = re.search(r'^%s\(\) \{\n(.*?)^\}\n' % name, text, re.M | re.S)
    return re.findall(r'"([0-9a-f]{64})"', m.group(1)) if m else []


def main():
    ap = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    ap.add_argument('--zx500-dsee', help='folder written by tools/zx500-dsee.py, to hash the $ZX500 members too')
    ap.add_argument('--cassette-art', help='folder written by tools/cassette-art.py, to hash the $CASSETTE members too (r45)')
    a = ap.parse_args()
    errors = []
    err = errors.append

    overlay = json.loads((PORT / 'overlay.json').read_text())
    target = json.loads((PORT / 'target.json').read_text())
    manifest = json.loads((HERE / 'release-manifest.json').read_text())
    install = (HERE / target['scripts']['Install']).read_text()
    remove = (HERE / target['scripts']['Remove']).read_text()
    new = {n['name']: n for n in overlay['new_members']}
    members = overlay['members']

    # 1. Every file under ui/ and bin/ is exactly one member's source.
    files = sorted(str(p.relative_to(HERE)) for d in ('ui', 'bin') for p in (PORT / d).rglob('*')
                   if p.is_file() and p.name != '.DS_Store' and '__pycache__' not in p.parts)
    sources = [n['source'] for n in new.values()] + [m['source'] for m in members.values() if 'source' in m]
    for f in files:
        if sources.count(f) != 1:
            err(f'{f}: source of {sources.count(f)} overlay members, expected 1')
    for s in sources:
        if not s.startswith(('$ZX500/', '$CASSETTE/')) and not (HERE / s).is_file():
            err(f'{s}: overlay source missing')

    # 2. Every new member is staged where, and as, overlay.json says, into a folder made and opened before it.
    lines = install.split('\n')
    puts = {}
    for i, l in enumerate(lines):
        m = PUT.match(l)
        if m:
            puts.setdefault(m.group(1), []).append((i, m.group(2) or m.group(3), m.group(4), m.group(5) or '0:0'))
    made, opened = [], []   # (line, path) for every mkdir -p / chmod 755 argument
    for i, l in enumerate(lines):
        args = [q or w for q, w in re.findall(r'"([^"]+)"|(\S+)', l)]
        args = args[:args.index('||')] if '||' in args else args
        if args[:3] == ['$BB', 'mkdir', '-p']:
            made += [(i, p) for p in args[3:]]
        if args[:3] == ['$BB', 'chmod', '755']:
            opened += [(i, p) for p in args[3:]]
    for name, n in new.items():
        want = (n['destination'], n['mode'], n.get('owner', '0:0'))
        got = puts.get(name, [])
        if [g[1:] for g in got] != [want]:
            err(f'{name}: install.sh put {[g[1:] for g in got]}, overlay.json says {want}')
            continue
        at, folder = got[0][0], posixpath.dirname(n['destination'])
        if folder == '$BIN':
            continue   # Sony's own folder
        if not any(i < at and (p == folder or p.startswith(folder + '/')) for i, p in made):
            err(f'{name}: {folder} is not made (mkdir -p) before its put')
        if not any(i < at and p == folder for i, p in opened):
            err(f'{name}: {folder} is not opened (chmod 755) before its put')

    # 3. Pins: each payload once, each equal to what it pins.
    released = {f['name']: f['sha256'] for f in manifest['files']}
    payload = manifest['values']['PAYLOAD_MEMBERS'].split() + list(new)
    pinned = {}
    for name, digest in PIN.findall(install):
        pinned.setdefault(name, []).append(digest)
    for name in payload:
        got = pinned.pop(name, [])
        if name in new:
            n = new[name]
            if n['source'].startswith('$ZX500/'):
                want = SHA((pathlib.Path(a.zx500_dsee) / n['source'][7:]).read_bytes()) if a.zx500_dsee else n['sha256']
            elif n['source'].startswith('$CASSETTE/'):
                want = SHA((pathlib.Path(a.cassette_art) / n['source'][10:]).read_bytes()) if a.cassette_art else n['sha256']
            else:
                want = SHA((HERE / n['source']).read_bytes()) if (HERE / n['source']).is_file() else None
            if n['sha256'] != want:
                err(f'{name}: overlay sha256 {n["sha256"][:12]}… but {n["source"]} is {str(want)[:12]}…')
        elif name in members:
            m = members[name]
            if 'source' in m:
                want = SHA((HERE / m['source']).read_bytes())
            else:
                want = json.loads((HERE / m['patch']).read_text())['after_sha256']
            if m['output_sha256'] != want:
                err(f'{name}: overlay output {m["output_sha256"][:12]}… but {m.get("source") or m["patch"]} gives {want[:12]}…')
        elif name == 'player':
            want = overlay['player']['output_sha256']
        else:
            want = released[name]
        if got != [want]:
            err(f'{name}: install.sh pins {[g[:12] for g in got]}, expected {want[:12] if want else want}')
    for name in pinned:
        err(f'{name}: install.sh pins a file that is not in the payload')
    loop = next((l for l in lines if l.strip().startswith('for member in ')), '')
    loop = loop.split(' in ', 1)[-1].replace('; do', '').split()
    if sorted(loop) != sorted(payload):
        err(f'install.sh member list: missing {sorted(set(payload) - set(loop))}, extra {sorted(set(loop) - set(payload))}, '
            f'{len(loop) - len(set(loop))} duplicates')

    # 4. Both scripts accept this build's player, launcher and shim, and the ones on the owner's player now.
    built = {'known_player': overlay['player']['output_sha256'], 'known_launcher': members['launcher']['output_sha256'],
             'known_dsee': new['dsee']['sha256']}
    for script, text in (('install.sh', install), ('remove.sh', remove)):
        for func in built:
            hashes = function_hashes(text, func)
            for what, digest in (('this build', built[func]), ('the installed player', INSTALLED[func])):
                if digest not in hashes:
                    err(f'{script} {func} lacks {what}\'s {digest[:12]}…')
        if function_hashes(text, 'known_dsee')[:1] != [built['known_dsee']]:
            err(f'{script} known_dsee must start with the shim this tree builds')

    # 4b. r41: the PEQ backend (wrapper, shim, profile, ui-helper) is recognised as built and as installed
    # (v1.5.1, the members' input), and the boot guard and both scripts agree on it.
    for func, name, scripts in (('known_wrapper', 'wrapper', ('install.sh', 'remove.sh')), ('known_shim', 'shim', ('install.sh',)),
                                ('known_profile', 'profile', ('install.sh',)), ('known_ui_helper', 'ui-helper', ('install.sh',))):
        for script in scripts:
            hashes = function_hashes(install if script == 'install.sh' else remove, func)
            for what, digest in (('this build', members[name]['output_sha256']), ('v1.5.1 (installed)', members[name]['input_sha256'])):
                if digest not in hashes:
                    err(f'{script} {func} lacks {what}\'s {digest[:12]}…')
            if hashes[:1] != [members[name]['output_sha256']]:
                err(f'{script} {func} must start with the {name} this tree ships')
    guard = (HERE / 'src/runtime/boot-guard.sh').read_text()
    edit = json.loads((HERE / members['guard']['patch']).read_text())
    if SHA(guard.encode()) != edit['before_sha256']:
        err('patches/boot-guard.json does not start from src/runtime/boot-guard.sh')
    else:
        lines = guard.splitlines(keepends=True)
        for e in reversed(edit['edits']):
            lines[e['start']:e['start'] + e['delete']] = e['insert']
        guard = ''.join(lines)
        value = lambda pattern, text: (re.findall(pattern, text, re.M) or [None])
        for name, pattern in (('wrapper', r'^WRAPPER_SHA=([0-9a-f]{64})$'),
                              ('shim', r'''^hash_is "\$ROOT/libsony_peq\.so" '([0-9a-f]{64})' \|\| rollback shim-checksum$'''),
                              ('profile', r'''^hash_is "\$ROOT/sony-peq-profile" '([0-9a-f]{64})' \|\| rollback reader-checksum$''')):
            if value(pattern, guard) != [members[name]['output_sha256']]:
                err(f'boot guard pins {name} {value(pattern, guard)}, this tree ships {members[name]["output_sha256"][:12]}…')
        for script, text in (('install.sh', install), ('remove.sh', remove)):
            for var in ('WRAPPER_SHA', 'BUILD_ID'):
                pattern = r'^%s=([0-9a-f]{64})$' % var
                if value(pattern, text) != value(pattern, guard):
                    err(f'{script} {var} {value(pattern, text)} differs from the boot guard\'s {value(pattern, guard)}')

    # 5. One revision everywhere.
    rev = target['revision']
    for script, text in (('install.sh', install), ('remove.sh', remove)):
        echoes = [l for l in text.split('\n') if 'echo' in l and 'NW-ZX300 port' in l]
        bad = [l.strip() for l in echoes if f'NW-ZX300 port {rev})' not in l]
        if not echoes or bad:
            err(f'{script}: echo lines must name {rev}: {bad or "none found"}')
    # r41: the build names the internal revision; the products people see name the dated version
    # (build-zx300.py fills {version} from ui/info/InfoVersion.js), never the revision.
    if rev not in target['build']:
        err(f'target.json: build must name {rev}')
    if any('{version}' not in p or rev in p for p in target['products'].values()):
        err(f'target.json: products must carry {{version}} and not {rev}')

    for e in errors:
        print('FAIL: ' + e)
    if errors:
        sys.exit(1)
    print(f'PASS members: {len(files)} files under ui/ and bin/ each ship once; {len(new)} new members staged as '
          f'overlay.json says; {len(payload)} payload pins and the member list match; known_* accept {rev} and the installed player')


if __name__ == '__main__':
    main()
