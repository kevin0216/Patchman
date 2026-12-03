"""Build the NW-ZX300 package (Nextman_NW-ZX300.zip, target.json package_name) from the official Patchman_NW-A55.zip release.

    python3 source/tools/build-zx300.py Patchman_NW-A55.zip OUTPUT_DIR --zx500-dsee DIR --cassette-art DIR [--zx300-player HgrmMediaPlayerApp_n]

Walkman One for ZX300 ships the exact player, audio daemon, boot script and
media client that Patchman v1.5.1 was built against (targets/nw-zx300/target.json).
So the A55 release payloads are the starting point. This tool:

  * verifies the upstream ZIP, its SHA256SUMS.txt, both UPGs, the installer
    scripts inside them and the payload bundle against this source tree;
  * applies the ZX300 layout overlay (targets/nw-zx300/overlay.json): line
    edits to one player resource and one top-bar QML file, each hash-checked
    before and after; every other payload is reused byte-for-byte;
  * rebuilds the payload bundle with the release's own tar/gzip layout, after
    proving that layout reproduces the upstream bundle exactly;
  * replaces the on-device Install/Remove scripts with targets/nw-zx300/*.sh,
    whose pinned hashes must match the rebuilt bundle (tools/pin-zx300.py
    regenerates them; tools/check-zx300-members.py checks every file ships);
  * re-signs both UPGs with the Walkman One key and renames the products;
  * writes README, manifest and checksums, then re-reads its own output.

With --zx300-player (Walkman One for ZX300's /system/etc/.mod/HgrmMediaPlayerApp_n,
see docs/ZX300-PORT.md) it also rebuilds the v1.5.1 player from source and
proves it equals the upstream payload the overlay starts from. --zx500-dsee
is the folder tools/zx500-dsee.py writes from your own NW-ZX500 firmware: Sony's
DSEE AI engine and model, which the overlay names as $ZX500/... and which are
never kept in this tree. Nothing here touches a device.
"""
import argparse, hashlib, importlib.util, io, json, pathlib, re, struct, subprocess, sys, tarfile, tempfile, zipfile, zlib

sys.dont_write_bytecode = True  # keep the source tree free of __pycache__
HERE = pathlib.Path(__file__).resolve().parent.parent
REPO = HERE.parent
SHA = lambda b: hashlib.sha256(b).hexdigest()


def load(name, file):
    spec = importlib.util.spec_from_file_location(name, HERE / 'tools' / file)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


upg = load('nwz_upg', 'nwz-upg.py')
qml = load('apply_player_patches', 'apply-player-patches.py')  # read() and edited()
FIXED_TIME = (2026, 11, 22, 0, 0, 0)


def check(cond, msg):
    if not cond:
        raise SystemExit('FAIL: ' + msg)


def write_bundle(infos, members):
    """tar.gz exactly as the v1.5.1 release wrote it: ustar, zero metadata, gzip level 9, mtime 0."""
    buf = io.BytesIO()
    with tarfile.open(fileobj=buf, mode='w', format=tarfile.USTAR_FORMAT) as out:
        for m in infos:
            info = tarfile.TarInfo(m.name)
            info.mode, info.uid, info.gid, info.uname, info.gname = m.mode, m.uid, m.gid, m.uname, m.gname
            info.mtime, info.type, info.size = m.mtime, m.type, len(members[m.name])
            out.addfile(info, io.BytesIO(members[m.name]))
    tar = buf.getvalue()
    z = zlib.compressobj(9, zlib.DEFLATED, -15)
    body = z.compress(tar) + z.flush()
    return b'\x1f\x8b\x08\x00\x00\x00\x00\x00\x02\xff' + body + struct.pack('<II', zlib.crc32(tar), len(tar) & 0xffffffff)


def source_bytes(source, zx500, cassette=None):
    """A new member's bytes: a file of this tree, $ZX500/NAME from the --zx500-dsee folder, or (r45)
    $CASSETTE/NAME from the --cassette-art folder (tools/cassette-art.py: Wampy's tapes and reels)."""
    if source.startswith('$ZX500/'):
        check(zx500, f'{source}: needs --zx500-dsee DIR (python3 source/tools/zx500-dsee.py, from your NW-ZX500 firmware)')
        return (pathlib.Path(zx500) / source[len('$ZX500/'):]).read_bytes()
    if source.startswith('$CASSETTE/'):
        check(cassette, f'{source}: needs --cassette-art DIR (python3 source/tools/cassette-art.py, from your Wampy installer)')
        return (pathlib.Path(cassette) / source[len('$CASSETTE/'):]).read_bytes()
    return (HERE / source).read_bytes()


def apply_overlay(members, overlay, zx500=None, verify=True, cassette=None):
    """Return the payload members with the ZX300 edits applied; every step is hash-checked.

    verify=False skips only the output pins: tools/pin-zx300.py computes them here and rewrites them."""
    out = dict(members)
    spec = overlay['player']
    player = members['player']
    check(SHA(player) == spec['input_sha256'], 'overlay: player input is not the v1.5.1 payload')
    patched = bytearray(player)
    for r in spec['resources']:
        edit = json.loads((HERE / r['patch']).read_text(encoding='utf-8'))
        raw = qml.edited(qml.read(player, r['offset'], r['compressed']), edit).encode()
        body = len(raw).to_bytes(4, 'big') + zlib.compress(raw, 9) if r['compressed'] else raw
        packed = len(body).to_bytes(4, 'big') + body
        check(len(packed) <= r['slot'], f"overlay: {r['patch']} exceeds its {r['slot']}-byte slot")
        patched[r['offset']:r['offset'] + r['slot']] = packed + b'\0' * (r['slot'] - len(packed))
    out['player'] = bytes(patched)
    check(not verify or SHA(out['player']) == spec['output_sha256'], 'overlay: ZX300 player hash differs from overlay.json')
    for name, m in overlay['members'].items():
        check(SHA(members[name]) == m['input_sha256'], f'overlay: {name} input')
        if 'patch' in m:
            edit = json.loads((HERE / m['patch']).read_text(encoding='utf-8'))
            out[name] = qml.edited(members[name].decode('utf-8'), edit).encode()
        else:
            out[name] = (HERE / m['source']).read_bytes()
        check(not verify or SHA(out[name]) == m['output_sha256'], f'overlay: {name} output')
    for n in overlay.get('new_members', []):
        check(n['name'] not in members, f'overlay: new member {n["name"]} already exists')
        out[n['name']] = source_bytes(n['source'], zx500, cassette)
        check(not verify or SHA(out[n['name']]) == n['sha256'], f'overlay: new member {n["name"]}')
    return out


def new_infos(overlay):
    """Tar headers for added payloads, with the same zero metadata as the release."""
    infos = []
    for n in overlay.get('new_members', []):
        info = tarfile.TarInfo(n['name'])
        info.mode, info.type = int(n['mode'], 8), tarfile.REGTYPE
        infos.append(info)
    return infos


def read_upg(data):
    with tempfile.NamedTemporaryFile(suffix='.UPG') as t:
        t.write(data)
        t.flush()
        return [body for _, _, body in upg.read(t.name, 'nw-wm1a', True)]


def write_upg(parts):
    with tempfile.TemporaryDirectory() as d:
        files = []
        for i, body in enumerate(parts):
            p = pathlib.Path(d) / f'{i}.bin'
            p.write_bytes(body)
            files.append(p)
        out = pathlib.Path(d) / 'NW_WM_FW.UPG'
        upg.create(out, files, 'nw-wm1a', True)
        return out.read_bytes()


def unpad(b):
    return b.rstrip(b'\0')


def main():
    ap = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    ap.add_argument('upstream_zip')
    ap.add_argument('output_dir')
    ap.add_argument('--zx300-player', help='Walkman One for ZX300 HgrmMediaPlayerApp_n, for an extra rebuild proof')
    ap.add_argument('--zx500-dsee', help='folder written by tools/zx500-dsee.py (DSEE Ultimate engine and model)')
    ap.add_argument('--cassette-art', help='folder written by tools/cassette-art.py (r45: Wampy\'s tapes and reels)')
    a = ap.parse_args()

    target = json.loads((HERE / 'targets/nw-zx300/target.json').read_text())
    manifest = json.loads((HERE / 'release-manifest.json').read_text())
    values = manifest['values']
    up = target['upstream']
    raw_zip = pathlib.Path(a.upstream_zip).read_bytes()
    check(SHA(raw_zip) == up['zip_sha256'], f"{a.upstream_zip} is not the v1.5.1 release ZIP")
    src = zipfile.ZipFile(io.BytesIO(raw_zip))
    folder = up['folder'] + '/'
    files = {n[len(folder):]: src.read(n) for n in src.namelist() if n.startswith(folder) and not n.endswith('/')}

    # 1. Upstream package integrity.
    for line in files['SHA256SUMS.txt'].decode().splitlines():
        digest, name = line.split(None, 1)
        check(SHA(files[name]) == digest, f'upstream checksum: {name}')
    for name, digest in manifest['release']['upg_sha256'].items():
        check(SHA(files[name]) == digest, f'upstream UPG differs from release-manifest: {name}')

    # 2. The scripts inside the UPGs are exactly this tree's A55 scripts.
    exec_file = (HERE / 'src/installer/exec_file.sh').read_bytes()
    inst = read_upg(files['Install/Data/Device/NW_WM_FW.UPG'])
    rem = read_upg(files['Remove/Data/Device/NW_WM_FW.UPG'])
    check(len(inst) == 3 and len(rem) == 2, 'unexpected UPG layout')
    check(unpad(inst[0]) == exec_file and unpad(rem[0]) == exec_file, 'exec_file.sh differs')
    check(unpad(inst[1]) == (HERE / 'src/installer/install.sh').read_bytes(), 'A55 install.sh differs')
    check(unpad(rem[1]) == (HERE / 'src/installer/remove.sh').read_bytes(), 'A55 remove.sh differs')
    for script, info in target['derived_from'].items():
        check(SHA((HERE / info['base']).read_bytes()) == info['base_sha256'], f'{info["base"]} changed; review {script}')

    # 3. Payload bundle: hash, members and every component hash.
    bundle = inst[2]
    size = int(values['BUNDLE_SIZE'])
    check(SHA(bundle[:size]) == values['BUNDLE_SHA'], 'bundle checksum')
    tar = tarfile.open(fileobj=io.BytesIO(bundle[:size]), mode='r:gz')
    infos = tar.getmembers()
    members = {m.name: tar.extractfile(m).read() for m in infos}
    check(sorted(members) == sorted(values['PAYLOAD_MEMBERS'].split()), 'bundle member list')
    expected = {f['name']: f['sha256'] for f in manifest['files']}
    for name, body in members.items():
        check(SHA(body) == expected[name], f'payload {name}')
    player_spec = json.loads((HERE / 'patches/player.json').read_text())
    check(SHA(members['player']) == player_spec['output_sha256'], 'player payload vs patches/player.json')
    print(f'PASS upstream v1.5.1 verified: ZIP, {len(files)} files, 2 UPGs, scripts, {len(members)} payloads')

    # 4. Optional proof from the ZX300 firmware itself.
    if a.zx300_player:
        base = pathlib.Path(a.zx300_player).read_bytes()
        check(SHA(base) == player_spec['input_sha256'], 'ZX300 _n player is not the supported Walkman One base')
        with tempfile.TemporaryDirectory() as d:
            subprocess.run([sys.executable, '-I', str(HERE / 'tools/apply-player-patches.py'), a.zx300_player, d],
                           check=True, stdout=subprocess.DEVNULL)
            rebuilt = pathlib.Path(d, 'HgrmMediaPlayerApp').read_bytes()
            check(rebuilt == members['player'], 'player rebuilt from ZX300 base differs from payload')
            check(pathlib.Path(d, 'ArtistAlbums.qml').read_bytes() == members['year-view'], 'year-view differs')
            check(pathlib.Path(d, 'Artists.qml').read_bytes() == members['photo-view'], 'photo-view differs')
        print('PASS player rebuilt from Walkman One for ZX300 _n equals the shipped payload')

    # 5. ZX300 layout overlay and rebuilt bundle.
    check(write_bundle(infos, members) == bundle[:size], 'bundle writer does not reproduce the upstream bundle on this host')
    overlay = json.loads((HERE / 'targets/nw-zx300/overlay.json').read_text())
    # r41: every file under ui/ and bin/ ships, staged and pinned as overlay.json says (prints its own PASS).
    members_check = [sys.executable, '-I', str(HERE / 'tools/check-zx300-members.py')]
    members_check += ['--zx500-dsee', a.zx500_dsee] if a.zx500_dsee else []
    members_check += ['--cassette-art', a.cassette_art] if a.cassette_art else []
    check(subprocess.run(members_check).returncode == 0, 'tools/check-zx300-members.py')
    zx_members = apply_overlay(members, overlay, a.zx500_dsee, cassette=a.cassette_art)
    changed = sorted(n for n in members if zx_members[n] != members[n])
    check(changed == sorted(['player', *overlay['members']]), f'unexpected changed payloads: {changed}')
    added = [n['name'] for n in overlay.get('new_members', [])]
    zx_bundle = write_bundle(infos + new_infos(overlay), zx_members)
    check(SHA(zx_bundle) == overlay['bundle_sha256'] and len(zx_bundle) == overlay['bundle_size'],
          f'ZX300 bundle {SHA(zx_bundle)} ({len(zx_bundle)} bytes) differs from overlay.json')
    zx_install = (HERE / target['scripts']['Install']).read_bytes()
    zx_remove = (HERE / target['scripts']['Remove']).read_bytes()
    inst_text = zx_install.decode()
    # r41: three bundle reads (checksum, probe, the one-pass unpack); four while contents mode cut members out one by one
    check(inst_text.count(f'head -c {len(zx_bundle)} ') == 3 and f"'{overlay['bundle_sha256']}'" in inst_text
          and str(size) not in inst_text and values['BUNDLE_SHA'] not in inst_text, 'install.sh bundle size/hash pins')
    for name, body in zx_members.items():
        check(f'hash_is "$TMP/files/{name}" "{SHA(body)}"' in inst_text, f'install.sh payload pin: {name}')
    loop = next(l for l in inst_text.splitlines() if l.strip().startswith('for member in '))
    names = loop.split(' in ', 1)[1].strip()
    check(names.endswith('; do') and sorted(names[:-4].split()) == sorted(zx_members), 'install.sh member list')
    for script, text in (('install.sh', inst_text), ('remove.sh', zx_remove.decode())):
        check(f'hash_is "$1" "{SHA(zx_members["player"])}"' in text, f'{script} known_player lacks the ZX300 player')
    print(f'PASS ZX300 overlay: {", ".join(changed)} changed; {", ".join(added) or "nothing"} added; '
          f'bundle {len(zx_bundle)} bytes sha256={SHA(zx_bundle)}')

    # 6. Assemble the ZX300 package.
    new = dict(files)
    new['Install/Data/Device/NW_WM_FW.UPG'] = write_upg([exec_file, zx_install, zx_bundle])
    new['Remove/Data/Device/NW_WM_FW.UPG'] = write_upg([exec_file, zx_remove])
    # r41: the version people see is the build's date and time (YYYY.MM.DD.HHMM), the one the Device
    # information page shows (ui/info/InfoVersion.js); rNN stays the port's internal revision. r43: a
    # local build may tag it, .TAG-COMMIT (tools/make-zx300.sh personal: .pb- and 8 hex digits).
    vm = re.search(r'^var version = "(\d{4}\.\d{2}\.\d{2}\.\d{4}(?:\.[a-z]+-[0-9a-f]{8})?)"$', (HERE / target['version_source']).read_text(), re.M)
    check(vm is not None, f'{target["version_source"]}: no YYYY.MM.DD.HHMM version')
    version = vm.group(1)
    for folder_name in ('Install', 'Remove'):
        key = f'{folder_name}/Data/Device/SWUpdate.xml'
        old = files[key].decode('iso-8859-1')
        a55 = f'<Product>Patchman v1.5.1 - {folder_name}</Product>'
        check(a55 in old, f'{key}: unexpected product line')
        product = target['products'][folder_name].format(version=version)
        new[key] = old.replace(a55, f'<Product>{product}</Product>').encode('iso-8859-1')
        # the updater's disclaimer box: UTF-16 with a BOM and CRLF, as upstream's; Traditional Chinese
        # has its own text, every other language the English
        texts = [k for k in files if k.startswith(f'{folder_name}/Data/Device/disclaimer_') and k.endswith('.txt')]
        check(len(texts) == 12, f'{folder_name}: {len(texts)} disclaimer files')
        notices = target['disclaimers'][folder_name]
        for k in texts:
            lang = k.rsplit('disclaimer_', 1)[1][:-4]
            text = notices.get(lang, notices['*']).replace('{product}', product).replace('{version}', version)
            new[k] = b'\xff\xfe' + (text.replace('\n', '\r\n') + '\r\n').encode('utf-16-le')
    new['README.md'] = (REPO / 'README-ZX300.md').read_bytes()
    del new['manifest.json'], new['SHA256SUMS.txt']
    pkg_manifest = {
        'name': target['name'], 'version': version, 'revision': target['revision'],
        'patchman_version': target['version'], 'build': target['build'],
        'target': target['target'], 'port_of': up['release'],
        'upstream_zip_sha256': up['zip_sha256'],
        'upg_sha256': {k: SHA(new[k]) for k in ('Install/Data/Device/NW_WM_FW.UPG', 'Remove/Data/Device/NW_WM_FW.UPG')},
        'scripts_sha256': {'install.sh': SHA(zx_install), 'remove.sh': SHA(zx_remove), 'exec_file.sh': SHA(exec_file)},
        'bundle_sha256': SHA(zx_bundle), 'bundle_size': len(zx_bundle),
        'upstream_bundle_sha256': values['BUNDLE_SHA'],
        'payloads': {n: SHA(b) for n, b in sorted(zx_members.items())},
        'zx300_changes': {
            n: {'upstream_sha256': SHA(members[n]), 'zx300_sha256': SHA(zx_members[n])} for n in changed},
        'zx300_added': {n: SHA(zx_members[n]) for n in added},
        'zx300_sources': [r['patch'] for r in overlay['player']['resources']]
                         + [m.get('patch') or m['source'] for m in overlay['members'].values()]
                         + [n['source'] for n in overlay.get('new_members', [])],
        'device_evidence': target['device_evidence'],
        'device_verification': 'Installed and checked on the owner\'s NW-ZX300 with Walkman One for ZX300 01.10 (see README).',
    }
    new['manifest.json'] = (json.dumps(pkg_manifest, indent=2) + '\n').encode()
    new['SHA256SUMS.txt'] = ''.join(f'{SHA(new[n])}  {n}\n' for n in sorted(new)).encode()

    out_dir = pathlib.Path(a.output_dir)
    out_dir.mkdir(parents=True, exist_ok=True)
    name = target['package_name']
    zip_path = out_dir / f'{name}.zip'
    buf = io.BytesIO()
    with zipfile.ZipFile(buf, 'w', zipfile.ZIP_DEFLATED, compresslevel=9) as z:
        for n in sorted(new):
            info = zipfile.ZipInfo(f'{name}/{n}', FIXED_TIME)
            info.compress_type = zipfile.ZIP_DEFLATED
            info.external_attr = 0o644 << 16
            z.writestr(info, new[n])
    zip_path.write_bytes(buf.getvalue())
    (out_dir / f'{name}.zip.sha256').write_text(f'{SHA(buf.getvalue())}  {name}.zip\n')

    # 7. Re-read the output exactly as a user would get it.
    out = zipfile.ZipFile(zip_path)
    got = {n[len(name) + 1:]: out.read(n) for n in out.namelist()}
    for line in got['SHA256SUMS.txt'].decode().splitlines():
        digest, n = line.split(None, 1)
        check(SHA(got[n]) == digest, f'output checksum {n}')
    i2 = read_upg(got['Install/Data/Device/NW_WM_FW.UPG'])
    r2 = read_upg(got['Remove/Data/Device/NW_WM_FW.UPG'])
    check(unpad(i2[1]) == zx_install and unpad(r2[1]) == zx_remove, 'output scripts')
    check(unpad(i2[0]) == exec_file and i2[2][:len(zx_bundle)] == zx_bundle, 'output exec/bundle')
    got_tar = tarfile.open(fileobj=io.BytesIO(i2[2][:len(zx_bundle)]), mode='r:gz')
    check({m.name: SHA(got_tar.extractfile(m).read()) for m in got_tar.getmembers()} == pkg_manifest['payloads'], 'output payloads')
    print(f'PASS wrote {zip_path} ({zip_path.stat().st_size} bytes) sha256={SHA(buf.getvalue())}')


if __name__ == '__main__':
    main()
