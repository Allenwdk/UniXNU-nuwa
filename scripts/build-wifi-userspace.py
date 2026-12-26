#!/usr/bin/env python3
"""Stage the native wpa_supplicant daemon, launchd job, and WCN7850 firmware for fuxi's Data addon."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import shutil
import struct
import subprocess
import sys
import tempfile
import urllib.request

DEVICE = Path(__file__).resolve().parents[1]
ATH12K_BOARD_MAGIC = b'QCA-ATH12K-BOARD\x00'
ATH12K_BD_IE_BOARD = 0
ATH12K_BD_IE_REGDB = 1
ATH12K_BD_IE_NAME = 0
ATH12K_BD_IE_DATA = 1


def _pad4(data: bytes) -> bytes:
    rem = len(data) % 4
    return data if rem == 0 else data + b'\x00' * (4 - rem)


def _fw_ie(ie_id: int, data: bytes) -> bytes:
    return struct.pack('<II', ie_id, len(data)) + _pad4(data)


def _extract_board2_entry(container: bytes, want_ie_id: int, want_name: str) -> bytes:
    if not container.startswith(ATH12K_BOARD_MAGIC):
        raise SystemExit('upstream board-2.bin missing QCA-ATH12K-BOARD magic')
    pos = len(_pad4(ATH12K_BOARD_MAGIC))
    want_bytes = want_name.encode('ascii')
    while pos + 8 <= len(container):
        ie_id, ie_len = struct.unpack_from('<II', container, pos)
        pos += 8
        aligned = (ie_len + 3) & ~3
        if pos + aligned > len(container):
            raise SystemExit('upstream board-2.bin truncated top-level IE')
        payload = container[pos:pos + ie_len]
        pos += aligned
        if ie_id != want_ie_id:
            continue
        sp = 0
        matched = False
        while sp + 8 <= len(payload):
            sid, slen = struct.unpack_from('<II', payload, sp)
            sp += 8
            saligned = (slen + 3) & ~3
            if sp + saligned > len(payload):
                raise SystemExit('upstream board-2.bin truncated sub-IE')
            sdata = payload[sp:sp + slen]
            sp += saligned
            if sid == ATH12K_BD_IE_NAME and sdata == want_bytes:
                matched = True
            elif sid == ATH12K_BD_IE_DATA and matched:
                return sdata
    raise SystemExit(f'upstream board-2.bin missing entry ie={want_ie_id} name={want_name}')


def _atomic_write(path: Path, data: bytes) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(dir=path.parent, prefix=path.name + '.', delete=False) as cache:
        temporary = Path(cache.name)
        cache.write(data)
    try:
        os.replace(temporary, path)
    finally:
        temporary.unlink(missing_ok=True)


def _fetch_upstream(firmware_identity: dict, name: str) -> bytes:
    url = (
        firmware_identity['repository'].rstrip('/') + '/-/raw/'
        + firmware_identity['revision'] + '/'
        + firmware_identity['directory'].strip('/') + '/' + name
    )
    req = urllib.request.Request(url, headers={'User-Agent': 'UniXNU-nuwa/1.0'})
    with urllib.request.urlopen(req, timeout=120) as response:
        return response.read()


def _matches(data: bytes, expected_bytes: int, expected_sha256: str) -> bool:
    return len(data) == expected_bytes and hashlib.sha256(data).hexdigest() == expected_sha256


def _load_local_firmware(rel_name: str, expected_bytes: int, expected_sha256: str, override_env: str = '') -> bytes:
    env_path = os.environ.get(override_env, '').strip() if override_env else ''
    candidates = ([Path(env_path).expanduser()] if env_path else []) + [
        DEVICE / '.cache/firmware/nuwa' / rel_name,
        DEVICE / '.cache/firmware/fuxi' / rel_name,
    ]
    found = next((p.resolve() for p in candidates if p.is_file()), None)
    if found is None:
        raise SystemExit(f"Missing nuwa WLAN firmware {rel_name} (checked: {[str(p) for p in candidates]})")
    data = found.read_bytes()
    if not _matches(data, expected_bytes, expected_sha256):
        raise SystemExit(f"nuwa WLAN firmware differs from manifest: {found}")
    return data


def _stage_manifest_file(firmware_identity: dict, firmware_source: Path, name: str, expected: dict) -> bytes:
    source = firmware_source / name
    if source.is_file():
        data = source.read_bytes()
        if _matches(data, expected['bytes'], expected['sha256']):
            return data
        if 'source_filename' not in expected:
            raise SystemExit(f'WCN7850 firmware differs from manifest: {name}')
    if 'source_filename' in expected:
        data = _load_local_firmware(expected['source_filename'], expected['bytes'], expected['sha256'])
    else:
        data = _fetch_upstream(firmware_identity, name)
        if not _matches(data, expected['bytes'], expected['sha256']):
            raise SystemExit(f'WCN7850 firmware differs from manifest: {name}')
    _atomic_write(source, data)
    return data


def assemble_board2(firmware_identity: dict, firmware_source: Path) -> bytes:
    spec = firmware_identity['board_2']
    dest_cache = firmware_source / spec['name']
    cached_data = dest_cache.read_bytes() if dest_cache.is_file() else None
    if cached_data is not None and _matches(cached_data, spec['bytes'], spec['sha256']):
        return cached_data

    bdf_spec = spec['bdf']
    bdf = _load_local_firmware(bdf_spec['filename'], bdf_spec['bytes'], bdf_spec['sha256'], 'NUWA_WLAN_BDF')

    if 'regdb' in spec:
        reg_spec = spec['regdb']
        regdb = _load_local_firmware(reg_spec['filename'], reg_spec['bytes'], reg_spec['sha256'])
    else:
        reg_spec = spec['upstream_regdb']
        upstream_cache = firmware_source / (reg_spec['filename'] + '.upstream')
        if cached_data is not None and _matches(cached_data, reg_spec['bytes'], reg_spec['sha256']):
            upstream = cached_data
        elif upstream_cache.is_file():
            upstream = upstream_cache.read_bytes()
        else:
            upstream = _fetch_upstream(firmware_identity, reg_spec['filename'])
            if not _matches(upstream, reg_spec['bytes'], reg_spec['sha256']):
                raise SystemExit(f"upstream WCN7850 {reg_spec['filename']} differs from manifest")
            _atomic_write(upstream_cache, upstream)
        if not _matches(upstream, reg_spec['bytes'], reg_spec['sha256']):
            raise SystemExit(f"upstream WCN7850 {reg_spec['filename']} differs from manifest")
        regdb = _extract_board2_entry(upstream, ATH12K_BD_IE_REGDB, reg_spec['regdb_name'])
        if not _matches(regdb, reg_spec['regdb_bytes'], reg_spec['regdb_sha256']):
            raise SystemExit('extracted REGDB IE differs from manifest')

    board_ie = _fw_ie(
        ATH12K_BD_IE_BOARD,
        _fw_ie(ATH12K_BD_IE_NAME, spec['board_name'].encode('ascii')) + _fw_ie(ATH12K_BD_IE_DATA, bdf),
    )
    regdb_ie = _fw_ie(
        ATH12K_BD_IE_REGDB,
        _fw_ie(ATH12K_BD_IE_NAME, reg_spec['regdb_name'].encode('ascii')) + _fw_ie(ATH12K_BD_IE_DATA, regdb),
    )
    board2 = _pad4(ATH12K_BOARD_MAGIC) + board_ie + regdb_ie
    if not _matches(board2, spec['bytes'], spec['sha256']):
        raise SystemExit(f"assembled {spec['name']} differs from manifest")
    _atomic_write(dest_cache, board2)
    return board2


def find_ath12k(explicit, unixnu):
    if explicit:
        p = Path(explicit).expanduser().resolve()
        if (p / 'tools/build-supplicant.py').is_file():
            return p
        raise SystemExit(f'Ath12kWifi missing tools/build-supplicant.py: {p}')
    candidates = [DEVICE / 'drivers/Ath12kWifi', unixnu / 'drivers/Ath12kWifi']
    feeds = unixnu / 'out/feeds'
    if feeds.is_dir():
        candidates.extend(sorted(feeds.glob('Ath12kWifi-*')))
    for c in candidates:
        if (c / 'tools/build-supplicant.py').is_file():
            return c.resolve()
    raise SystemExit('Cannot locate Ath12kWifi component checkout; pass --component')


def main():
    default_pagesize = int(os.environ.get('UNIXNU_PAGE_SIZE') or '16384')
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('output', type=Path)
    parser.add_argument('target', choices=('ios27', 'macos27'))
    parser.add_argument('--unixnu', type=Path, default=DEVICE.parent / 'UniXNU')
    parser.add_argument('--component', type=Path, default=None, help='Path to Ath12kWifi checkout')
    parser.add_argument('--firmware', type=Path, default=DEVICE / '.cache/firmware/wcn7850')
    parser.add_argument('--pagesize', type=int, default=default_pagesize, choices=(4096, 16384),
                        help='Code-signature page size in bytes (default: UNIXNU_PAGE_SIZE or 16384)')
    args = parser.parse_args()

    out = args.output.resolve()
    out.mkdir(parents=True, exist_ok=True)
    (out / 'report.json').unlink(missing_ok=True)

    unixnu = args.unixnu.expanduser().resolve()
    component = find_ath12k(args.component, unixnu)
    firmware_prefix = re.search(
        r'^#define SHENG_WIFI_FIRMWARE_PREFIX "([^"]+)"$',
        (DEVICE / 'package/WifiFirmware.h').read_text(),
        re.M,
    ).group(1)

    firmware_source = args.firmware.expanduser().resolve()
    firmware_identity = json.loads((DEVICE / 'firmware/wcn7850/manifest.json').read_text())
    firmware_manifest = firmware_identity['files']
    has_board2_spec = 'board_2' in firmware_identity
    required = {'amss.bin', 'm3.bin'} if has_board2_spec else {'amss.bin', 'm3.bin', 'board-2.bin'}
    if not required <= firmware_manifest.keys():
        raise SystemExit('missing required WCN7850 firmware inputs in manifest')

    shutil.rmtree(out / 'firmware', ignore_errors=True)
    (out / 'firmware').mkdir()
    for name, expected in firmware_manifest.items():
        if name not in ('amss.bin', 'amss2.bin', 'm3.bin', 'board-2.bin', 'qdss_cfg.bin'):
            raise SystemExit('unsupported WCN7850 firmware name: ' + name)
        data = _stage_manifest_file(firmware_identity, firmware_source, name, expected)
        (out / 'firmware' / name).write_bytes(data)

    if has_board2_spec:
        board2_data = assemble_board2(firmware_identity, firmware_source)
        (out / 'firmware' / firmware_identity['board_2']['name']).write_bytes(board2_data)

    join = os.environ.get('UNIXNU_WIFI_JOIN')
    if join:
        (out / 'firmware/join.txt').write_bytes(Path(join).read_bytes())

    macos = args.target == 'macos27'
    supplicant_target = 'macos' if macos else 'ios'
    subprocess.run(['bash', str(component / 'tools/fetch-sources.sh')], check=True)
    subprocess.run([sys.executable, str(component / 'tools/build-supplicant.py'), '--target', supplicant_target], check=True)

    for name in ('bin', 'etc/wifi', 'daemons'):
        (out / name).mkdir(parents=True, exist_ok=True)
    binary = out / 'bin/unixnu-wpa_supplicant'
    shutil.copy2(component / f'out/wpa-{supplicant_target}/bin/wpa_supplicant', binary)
    binary.chmod(0o755)

    entitlements = out / 'entitlements.plist'
    entitlements.write_bytes(plistlib.dumps({} if macos else {'com.apple.private.security.no-container': True}))
    subprocess.run([
        'codesign', '--force', '--sign', '-', '--pagesize', str(args.pagesize),
        '--identifier', 'org.unixnu.wifi.supplicant',
        '--entitlements', str(entitlements), str(binary),
    ], check=True)
    subprocess.run(['codesign', '--verify', '--strict', str(binary)], check=True)
    detail = subprocess.run(
        ['codesign', '--display', '--verbose=4', str(binary)],
        check=True, capture_output=True, text=True,
    ).stderr
    match = re.search(r'^CDHash=([0-9a-f]{40})$', detail, re.M)
    if not match:
        raise SystemExit('signed supplicant has no CDHash')

    (out / 'etc/wifi/wpa_supplicant.conf').write_text(
        '# Networks arrive from the native Wi-Fi control channel.\nap_scan=1\n'
    )
    job = {
        'Label': 'org.unixnu.wifi.supplicant',
        'ProgramArguments': [
            '/private/var/ngpu/bin/unixnu-wpa_supplicant' if macos else '/usr/libexec/unixnu-wpa_supplicant',
            '-Dsheng', '-ien0', '-c/private/var/ngpu/etc/wifi/wpa_supplicant.conf', '-q', '-s',
        ],
        'RunAtLoad': True,
        'KeepAlive': True,
        'ThrottleInterval': 3,
        'UserName': 'root',
        'Umask': 0o77,
        'ProcessType': 'Interactive',
    }
    (out / 'daemons/org.unixnu.wifi.supplicant.plist').write_bytes(plistlib.dumps(job))

    if not macos and (DEVICE / 'package/fuxi-logdump.m').is_file():
        sdk = subprocess.check_output(['xcrun', '--sdk', 'iphoneos', '--show-sdk-path'], text=True).strip()
        logdump_bin = out / 'bin/fuxi-logdump'
        subprocess.run([
            'xcrun', 'clang',
            '-target', 'arm64e-apple-ios27.0',
            '-isysroot', sdk,
            '-O2', '-g0', '-fobjc-arc',
            '-framework', 'Foundation',
            str(DEVICE / 'package/fuxi-logdump.m'),
            '-o', str(logdump_bin),
        ], check=True)
        logdump_bin.chmod(0o755)
        logdump_ent = out / 'logdump-entitlements.plist'
        logdump_ent.write_bytes(plistlib.dumps({
            'com.apple.private.security.no-container': True,
            'platform-application': True,
            'com.apple.private.logging.diagnostic': True,
            'com.apple.diagnosticd.diagnostic': True,
            'com.apple.private.logging.stream': True,
        }))
        subprocess.run([
            'codesign', '--force', '--sign', '-', '--pagesize', str(args.pagesize),
            '--identifier', 'org.unixnu.fuxi.logdump',
            '--entitlements', str(logdump_ent), str(logdump_bin),
        ], check=True)
        subprocess.run(['codesign', '--verify', '--strict', str(logdump_bin)], check=True)
        logdump_job = {
            'Label': 'org.unixnu.fuxi.logdump',
            'ProgramArguments': ['/usr/libexec/fuxi-logdump'],
            'RunAtLoad': True,
            'KeepAlive': {'SuccessfulExit': False},
            'ThrottleInterval': 5,
            'UserName': 'root',
        }
        (out / 'daemons/org.unixnu.fuxi.logdump.plist').write_bytes(plistlib.dumps(logdump_job))

    files = [
        path for name in ('bin', 'etc/wifi', 'daemons', 'firmware')
        for path in sorted((out / name).rglob('*')) if path.is_file()
    ]
    (out / 'report.json').write_text(json.dumps({
        'built': True,
        'target': args.target,
        'cdhash': match[1],
        'hardware_verified': False,
        'firmware_prefix': firmware_prefix,
        'daemons_prefix': 'Library/LaunchDaemons' if macos else 'daemons',
        'files': {str(path.relative_to(out)): hashlib.sha256(path.read_bytes()).hexdigest() for path in files},
        'supplicant': json.loads((component / f'out/wpa-{supplicant_target}/report.json').read_text()),
    }, indent=2) + '\n')
    print(f'staged signed native Wi-Fi service: {out}; CDHash {match[1]}')


if __name__ == '__main__':
    main()
