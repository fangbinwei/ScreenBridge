"""Test Sparkle signing on macOS or public verification with OpenSSL 3 and disposable fixtures."""
import argparse
import base64
import hashlib
import json
import os
from pathlib import Path
import plistlib
import runpy
import secrets
import shutil
import subprocess
import sys
import tempfile
import unittest
import zipfile
from xml.etree import ElementTree


PKCS8_HEADER = bytes.fromhex('302e020100300506032b657004220420')


def keypair():
    # Generate a one-run Ed25519 seed, then let OpenSSL derive its public key.
    seed = secrets.token_bytes(32)
    pkcs8 = PKCS8_HEADER + seed
    spki = subprocess.check_output([OPENSSL, 'pkey', '-inform', 'DER', '-pubout', '-outform', 'DER'],
                                   input=pkcs8)
    return base64.b64encode(seed).decode(), base64.b64encode(spki[-32:]).decode()


class Fixture:
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.script = self.root / 'scripts/sign-appcast.py'
        self.script.parent.mkdir()
        shutil.copyfile(Path(__file__).with_name('sign-appcast.py'), self.script)
        (self.root / 'VERSION').write_text('1.2.3\n43\n')
        self.key, public = keypair()
        (self.root / 'Resources').mkdir()
        (self.root / 'Resources/SparklePublicKey.txt').write_text(public + '\n')
        self.archive = self.root / 'ScreenBridge-1.2.3-universal.zip'
        self.source = self.root / 'ScreenBridge-1.2.3-source.zip'
        self.feed = self.root / 'appcast.xml'
        self.sums = self.root / 'SHA256SUMS'
        self.info = {
            'CFBundleIdentifier': 'local.screenbridge.app', 'CFBundleShortVersionString': '1.2.3',
            'ScreenBridgeRepository': 'fangbinwei/ScreenBridge',
            'CFBundleVersion': '43', 'LSMinimumSystemVersion': '13.0', 'SUPublicEDKey': public,
            'SUFeedURL': 'https://screenbridge.nicelittle.app/appcast.xml', 'SURequireSignedFeed': True,
            'SURequireFeedBundleIdentifier': True, 'SUVerifyUpdateBeforeExtraction': True,
            'SUAllowsAutomaticUpdates': False, 'SUAutomaticallyUpdate': False, 'SUAllowsPackageUpdates': False,
            'SUEnableAutomaticChecks': False, 'SUEnableSystemProfiling': False,
            'SUSignedFeedFailureExpirationInterval': 0
        }
        self.package()

    def package(self):
        with zipfile.ZipFile(self.archive, 'w') as archive:
            archive.writestr('ScreenBridge.app/Contents/Info.plist', plistlib.dumps(self.info))
        self.source.write_bytes(b'test source')
        self.sums.write_text(''.join(f'{hashlib.sha256(p.read_bytes()).hexdigest()}  {p.name}\n'
                                     for p in (self.archive, self.source)))

    def invoke(self, verify=False, fails=False, key=None, release_json=None):
        env = os.environ.copy()
        mode = ['--verify'] if verify else ['--tool', TOOL]
        if release_json:
            mode += ['--release-json', release_json]
        if not verify:
            env['SPARKLE_PRIVATE_KEY'] = self.key if key is None else key
        result = subprocess.run([sys.executable, self.script, '--directory', self.root, *mode],
                                env=env, capture_output=True, text=True)
        self.assertNotIn(self.key, result.stdout + result.stderr)
        self.assertEqual(result.returncode != 0, fails, result.stderr)
        return result.stderr


class PublicVerificationTests(Fixture, unittest.TestCase):
    """Build the Sparkle trailer independently to exercise the Linux Pages path."""

    def signature(self, path):
        result = subprocess.check_output(
            [OPENSSL, 'pkeyutl', '-sign', '-rawin', '-keyform', 'DER', '-inkey', '/dev/stdin', '-in', path],
            input=PKCS8_HEADER + base64.b64decode(self.key))
        return base64.b64encode(result).decode()

    def make_feed(self):
        body = APPCAST['feed_body']('1.2.3', '43', self.archive, self.signature(self.archive))
        self.feed.write_bytes(body)
        trailer = f'<!-- sparkle-signatures:\nedSignature: {self.signature(self.feed)}\nlength: {len(body)}\n-->\n'
        self.feed.write_bytes(body + trailer.encode('ascii'))

    def test_public_verifier_checks_both_signatures(self):
        self.make_feed()
        self.invoke(verify=True)
        for path in (self.feed, self.archive):
            with self.subTest(file=path.name):
                data = path.read_bytes()
                # Keep the size stable so a length mismatch cannot mask a missing signature check.
                changed = bytearray(data)
                changed[0] ^= 1
                path.write_bytes(changed)
                error = self.invoke(verify=True, fails=True)
                self.assertIn('Signature does not match', error)
                path.write_bytes(data)

    def test_signed_archive_for_another_repository(self):
        self.info['ScreenBridgeRepository'] = 'other/ScreenBridge'
        self.package()
        self.make_feed()
        self.assertIn('Wrong app', self.invoke(verify=True, fails=True))

    def test_restore_from_single_download_release(self):
        self.make_feed()
        signed = self.feed.read_bytes()
        self.feed.unlink()
        self.source.unlink()
        self.sums.unlink()
        release = self.root / 'release.json'
        encoded = base64.b64encode(signed).decode()
        marker = f'<!-- screenbridge-appcast-v1:{encoded} -->'
        release.write_text(json.dumps(dict(tag_name='v1.2.3', body=f'Download\r\n\r\n{marker}\r\n')))
        self.invoke(verify=True, release_json=release)
        self.assertEqual(self.feed.read_bytes(), signed)

        for tag, body in [('v1.2.4', marker), ('v1.2.3', ''), ('v1.2.3', None),
                          ('v1.2.3', marker + '\n' + marker),
                          ('v1.2.3', marker.replace(encoded, '!')),
                          ('v1.2.3', marker.replace(encoded, 'A' * 22000)),
                          ('v1.2.3', marker.replace(encoded, base64.b64encode(b'!' + signed[1:]).decode()))]:
            release.write_text(json.dumps(dict(tag_name=tag, body=body)))
            self.invoke(verify=True, fails=True, release_json=release)
            self.assertEqual(self.feed.read_bytes(), signed)

        release.write_text(json.dumps(dict(tag_name='v1.2.3', body=marker)))
        self.archive.write_bytes(b'!' + self.archive.read_bytes()[1:])
        self.feed.unlink()
        self.assertIn('Signature does not match', self.invoke(verify=True, fails=True, release_json=release))
        self.assertFalse(self.feed.exists())


class AppcastTests(Fixture, unittest.TestCase):
    def test_valid_release_and_public_verification(self):
        self.invoke()
        self.invoke(verify=True)
        data = self.feed.read_bytes()
        channel = ElementTree.fromstring(data).find('channel')
        ns = {'sparkle': 'http://www.andymatuschak.org/xml-namespaces/sparkle'}
        self.assertEqual(channel.findtext('sparkle:bundleIdentifier', namespaces=ns), 'local.screenbridge.app')
        item = channel.find('item')
        self.assertEqual(item.findtext('sparkle:version', namespaces=ns), '43')
        self.assertEqual(item.findtext('sparkle:shortVersionString', namespaces=ns), '1.2.3')
        enclosure = item.find('enclosure')
        self.assertEqual(enclosure.get('url'), 'https://github.com/fangbinwei/ScreenBridge/releases/'
                         'download/v1.2.3/ScreenBridge-1.2.3-universal.zip')
        self.assertEqual(int(enclosure.get('length')), self.archive.stat().st_size)
        self.assertEqual(self.sums.read_text().splitlines()[2:], [hashlib.sha256(data).hexdigest() + '  appcast.xml'])
        # Check that Sparkle itself accepts both signatures too.
        signature = enclosure.get('{' + ns['sparkle'] + '}edSignature')
        for args in [[self.feed], [self.archive, signature]]:
            subprocess.run([TOOL, '--verify', '-f', '-', *args], input=(self.key + '\n').encode(),
                           check=True, capture_output=True)

    def test_corrupt_or_truncated_release(self):
        self.invoke()
        data = self.feed.read_bytes()
        for broken in (data.replace(b'github.com', b'bad.example'), data[:-3], data + b'ignored'):
            self.feed.write_bytes(broken)
            self.invoke(verify=True, fails=True)
        self.feed.write_bytes(data)
        archive = self.archive.read_bytes()
        for broken in (archive[:-1], archive[:-1] + bytes([archive[-1] ^ 1])):
            self.archive.write_bytes(broken)
            self.invoke(verify=True, fails=True)

    def test_even_a_signed_feed_must_match_the_release(self):
        self.invoke()
        data = self.feed.read_bytes().split(b'<!-- sparkle-signatures:')[0]
        for changed in (data.replace(b'github.com', b'other.example'), data.replace(b'>43<', b'>44<')):
            self.feed.write_bytes(changed)
            subprocess.run([TOOL, '--disable-signing-warning', '-p', '-f', '-', self.feed],
                           input=(self.key + '\n').encode(), check=True, capture_output=True)
            self.invoke(verify=True, fails=True)

    def test_wrong_key_missing_key_and_changed_payload(self):
        self.invoke(fails=True, key='')
        self.invoke(fails=True, key=keypair()[0])
        self.archive.write_bytes(b'unexpected archive')
        self.invoke(fails=True)
        self.assertFalse(self.feed.exists())
        self.assertNotIn('appcast.xml', self.sums.read_text())

    def test_wrong_build_or_update_policy(self):
        for name, value in [('CFBundleIdentifier', 'local.screenbridge.app.dev'), ('CFBundleVersion', '42'),
                            ('ScreenBridgeRepository', 'other/ScreenBridge'),
                            ('SUPublicEDKey', keypair()[1]), ('SURequireSignedFeed', False),
                            ('SUAutomaticallyUpdate', True)]:
            old, self.info[name] = self.info[name], value
            self.package()
            self.invoke(fails=True)
            self.info[name] = old
        self.assertFalse(self.feed.exists())


if __name__ == '__main__':
    os.environ.pop('SPARKLE_PRIVATE_KEY', None)
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument('--tool', type=Path, help='Sparkle sign_update executable')
    mode.add_argument('--verify-only', action='store_true', help='Test public verification without Sparkle')
    args = parser.parse_args()
    TOOL = args.tool.resolve() if args.tool else None
    APPCAST = runpy.run_path(str(Path(__file__).with_name('sign-appcast.py')))
    OPENSSL = APPCAST['openssl']()
    unittest.main(argv=[sys.argv[0], 'PublicVerificationTests' if args.verify_only else 'AppcastTests'])
