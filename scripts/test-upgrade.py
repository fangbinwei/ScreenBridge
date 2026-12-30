#!/usr/bin/env python3
"""Opt-in macOS test of Sparkle installation. Run in a logged-in desktop session.

Uses two temporary ad hoc builds, a throwaway signing key and a loopback feed.
No ScreenBridge binary, Accessibility access, Keychain item or online feed is used.
"""
import argparse
import contextlib
import http.server
import os
import plistlib
import runpy
import shutil
import subprocess
import tempfile
import threading
import time
import uuid
from pathlib import Path
from urllib.parse import urlsplit


ROOT = Path(__file__).resolve().parents[1]
SIGNING = runpy.run_path(str(ROOT / 'scripts' / 'sign-appcast.py'))


class Feed(http.server.BaseHTTPRequestHandler):
    routes = {}

    def do_GET(self):
        data = self.routes.get(urlsplit(self.path).path)
        if data is None:
            return self.send_error(404)
        self.send_response(200)
        self.send_header('Content-Type', 'application/xml' if 'xml' in self.path else 'application/zip')
        self.send_header('Content-Length', str(len(data)))
        self.end_headers()
        if self.path.startswith('/interrupted/') and self.path.endswith('.zip'):
            data = data[:len(data) // 2]
        self.wfile.write(data)

    def log_message(self, *args):
        pass


def command(*args, **kwargs):
    return subprocess.check_output(args, **kwargs).strip()


@contextlib.contextmanager
def disposable_bundle():
    # cfprefsd and Sparkle's external installer don't always inherit CFFIXED_USER_HOME.
    # Limit cleanup to this run's fresh random identifier. Downloads that fail
    # halfway can leave nonempty installation and URLSession caches.
    bundle = 'local.upgradefixture.' + uuid.uuid4().hex
    library = Path.home() / 'Library'
    pref = library / 'Preferences' / (bundle + '.plist')
    cache = library / 'Caches' / bundle
    if os.path.lexists(pref) or os.path.lexists(cache):
        raise RuntimeError('Fixture identifier already exists')
    try:
        yield bundle
    finally:
        try:
            if pref.is_file() and not pref.is_symlink():
                subprocess.run(['/usr/bin/defaults', 'delete', bundle], capture_output=True)
                if pref.is_file() and not pref.is_symlink() and plistlib.loads(pref.read_bytes()) == {}:
                    pref.unlink(missing_ok=True)
        finally:
            if cache.is_dir() and not cache.is_symlink():
                shutil.rmtree(cache)


def build(dest, info, executable, framework):
    app = dest / 'UpdateFixture.app'
    contents = app / 'Contents'
    (contents / 'MacOS').mkdir(parents=True)
    (contents / 'Info.plist').write_bytes(plistlib.dumps(info))
    shutil.copy(executable, contents / 'MacOS')
    command('ditto', framework, contents / 'Frameworks' / framework.name)
    command('codesign', '--force', '--sign', '-', app, stderr=subprocess.PIPE)
    command('codesign', '--verify', '--deep', '--strict', app)
    return app


def run_app(dest, app):
    home = dest / 'home'
    (home / 'Library' / 'Preferences').mkdir(parents=True)
    (home / 'Library' / 'Caches').mkdir()
    result = dest / 'result'
    env = dict(os.environ, HOME=str(home), CFFIXED_USER_HOME=str(home), TMPDIR=str(home) + '/')
    with subprocess.Popen([app / 'Contents/MacOS/UpdateFixture'], env=env) as proc:
        try:
            deadline = time.monotonic() + 45
            while time.monotonic() < deadline:
                rows = result.read_text().splitlines() if result.exists() else []
                if 'started 2' in rows or proc.poll() not in (None, 0):
                    return rows
                time.sleep(0.2)
            raise TimeoutError(f'No result from Sparkle, saw {rows}')
        finally:
            if proc.poll() is None:
                proc.terminate()


def test(root, base, scenario, bundle, executable, framework, signer, private, public):
    dest = root / scenario
    bridge = scenario.startswith("bridge-")
    origin = f'{base}/{scenario}'
    info = dict(CFBundleName='UpdateFixture', CFBundleExecutable='UpdateFixture', CFBundleIdentifier=bundle,
                CFBundlePackageType='APPL', CFBundleVersion='1', CFBundleShortVersionString='1.0.0', LSUIElement=True,
                SUFeedURL=origin + '/appcast.xml',
                SUPublicEDKey=public, SUVerifyUpdateBeforeExtraction=True, SURequireSignedFeed=True,
                SUSignedFeedFailureExpirationInterval=0, SUAllowsPackageUpdates=False,
                SURequireFeedBundleIdentifier=True, SUEnableAutomaticChecks=False, SUAllowsAutomaticUpdates=False,
                SUAutomaticallyUpdate=False, SUEnableSystemProfiling=False)
    app = build(dest, info, executable, framework)
    new = build(dest / 'release', dict(info, CFBundleVersion='2', CFBundleShortVersionString='1.1.0'), executable, framework)
    archive = dest / 'ScreenBridge-1.1.0-universal.zip'
    command('ditto', '-c', '-k', '--norsrc', '--noextattr', '--keepParent', new, archive)
    signature = SIGNING['sign'](signer, archive, private)
    zipped = archive.read_bytes()
    feed = dest / 'appcast.xml'
    identity = bundle + '.other' if scenario == 'wrong-id' else bundle
    # Use the production feed and signing code. Only replace the identity and host.
    xml = SIGNING['feed_body']('1.1.0', '2', archive, signature)
    xml = xml.replace(SIGNING['RELEASES'].encode(), origin.encode())
    feed.write_bytes(xml.replace(SIGNING['BUNDLE'].encode(), identity.encode()))
    SIGNING['sign'](signer, feed, private)
    xml = feed.read_bytes()
    if scenario in ('bad-feed', 'bridge-bad-feed'):
        xml = xml.replace(b'<title>ScreenBridge', b'<title>ScreenBridgX')
    if bridge:
        # Do not serve the fallback URL. Success requires the production bridge.
        feed.write_bytes(xml)
    else:
        Feed.routes[f'/{scenario}/appcast.xml'] = xml
    if scenario == 'tampered':
        zipped = zipped[:-1] + bytes([zipped[-1] ^ 1])
    if scenario != 'missing':
        Feed.routes[f'/{scenario}/download/v1.1.0/{archive.name}'] = zipped

    rows = run_app(dest, app)
    command('codesign', '--verify', '--deep', '--strict', app)
    version = plistlib.loads((app / 'Contents/Info.plist').read_bytes())['CFBundleVersion']
    if scenario in ('success', 'bridge-success'):
        ok = 'approved' in rows and 'ready' in rows and 'started 2' in rows and version == '2'
    else:
        ok = version == '1' and 'ready' not in rows and bool(rows) and rows[-1].startswith('rejected ')
        if scenario in ('bad-feed', 'wrong-id', 'bridge-bad-feed'):
            ok = ok and 'approved' not in rows and 'SUSparkleErrorDomain:1000' in rows[-1]
        elif scenario in ('missing', 'interrupted'):
            ok = ok and 'approved' in rows and 'SUSparkleErrorDomain:2001' in rows[-1]
        elif scenario == 'tampered':
            ok = ok and 'approved' in rows and 'SUSparkleErrorDomain:3002' in rows[-1]
    if not ok:
        raise RuntimeError(f'{scenario} failed, final build {version}, observed {rows}')
    print(f'PASS {scenario} (build {version}, {rows[-1]})')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--sparkle-dir', type=Path, required=True, help='SwiftPM artifact containing bin and Sparkle.xcframework')
    args = parser.parse_args()
    framework = args.sparkle_dir / 'Sparkle.xcframework' / 'macos-arm64_x86_64' / 'Sparkle.framework'
    signer = args.sparkle_dir / 'bin' / 'sign_update'
    os.environ.pop('SPARKLE_PRIVATE_KEY', None)
    private, public = command('swift', '-e', '''
import CryptoKit
let key = Curve25519.Signing.PrivateKey()
print(key.rawRepresentation.base64EncodedString(), key.publicKey.rawRepresentation.base64EncodedString())
''').split()
    server = http.server.HTTPServer(('127.0.0.1', 0), Feed)
    with tempfile.TemporaryDirectory(prefix='test-upgrade.') as tmp, server:
        root = Path(tmp).resolve()
        executable = root / 'UpdateFixture'
        source = ROOT / 'Tests' / 'LiveChecks' / 'UpdateFixture.swift'
        command('swiftc', '-parse-as-library', '-F', framework.parent, '-framework', 'Sparkle',
                '-Xlinker', '-rpath', '-Xlinker', '@executable_path/../Frameworks', '-o', executable, source,
                ROOT / 'Sources' / 'ScreenBridge' / 'UpdateFeedBridge.swift')
        base = f'http://127.0.0.1:{server.server_port}'
        threading.Thread(target=server.serve_forever, daemon=True).start()
        try:
            for scenario in ['bad-feed', 'wrong-id', 'missing', 'interrupted', 'tampered', 'success',
                             'bridge-bad-feed', 'bridge-success']:
                with disposable_bundle() as bundle:
                    test(root, base, scenario, bundle, executable, framework, signer, private.decode(), public.decode())
        finally:
            server.shutdown()


if __name__ == '__main__':
    main()
