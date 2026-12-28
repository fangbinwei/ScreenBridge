"""Sign the release ZIP and appcast on macOS or verify both on a Pages runner."""
import argparse
import base64
import functools
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import subprocess
import sys
import tempfile
import zipfile


ROOT = Path(__file__).resolve().parents[1]
REPOSITORY = 'fangbinwei/ScreenBridge'
RELEASES = f'https://github.com/{REPOSITORY}/releases'
FEED = 'https://screenbridge.nicelittle.app/appcast.xml'
BUNDLE = 'local.screenbridge.app'
MAX_FEED = 16384


@functools.lru_cache(maxsize=1)
def openssl():
    # The macOS system openssl is LibreSSL, which lacks Ed25519 pkeyutl.
    if sys.platform == 'darwin':
        prefix = subprocess.check_output(['brew', '--prefix', 'openssl@3'], text=True).strip()
        return Path(prefix) / 'bin/openssl'
    return 'openssl'


def decode(encoded, size):
    raw = base64.b64decode(encoded, validate=True)
    if len(raw) != size or base64.b64encode(raw).decode('ascii') != encoded:
        raise ValueError('Invalid public key or signature')
    return raw


def verify_signature(path, signature, public_key):
    # Wrap the raw public key in an Ed25519 SubjectPublicKeyInfo (RFC 8410).
    with tempfile.TemporaryDirectory() as work:
        key = Path(work) / 'key.der'
        sig = Path(work) / 'signature'
        key.write_bytes(bytes.fromhex('302a300506032b6570032100') + decode(public_key, 32))
        sig.write_bytes(decode(signature, 64))
        result = subprocess.run([openssl(), 'pkeyutl', '-verify', '-rawin', '-pubin',
                                 '-keyform', 'DER', '-inkey', key, '-in', path, '-sigfile', sig],
                                capture_output=True)
        if result.returncode:
            raise ValueError('Signature does not match the pinned public key')


def check_bundle(archive, version, build, public_key):
    with zipfile.ZipFile(archive) as bundle:
        info = 'ScreenBridge.app/Contents/Info.plist'
        if bundle.namelist().count(info) != 1 or bundle.getinfo(info).file_size > 65536:
            raise ValueError('Missing or unexpected app metadata')
        metadata = plistlib.loads(bundle.read(info))
    expected = {'CFBundleIdentifier': BUNDLE, 'ScreenBridgeRepository': REPOSITORY,
                'CFBundleShortVersionString': version,
                'CFBundleVersion': build, 'LSMinimumSystemVersion': '13.0',
                'SUFeedURL': FEED, 'SUPublicEDKey': public_key, 'SUSignedFeedFailureExpirationInterval': 0}
    required = ('SURequireSignedFeed', 'SURequireFeedBundleIdentifier', 'SUVerifyUpdateBeforeExtraction')
    disabled = ('SUAllowsAutomaticUpdates', 'SUAutomaticallyUpdate', 'SUAllowsPackageUpdates',
                'SUEnableAutomaticChecks', 'SUEnableSystemProfiling')
    if (not isinstance(metadata, dict) or any(metadata.get(k) != v for k, v in expected.items())
            or any(metadata.get(k) is not True for k in required)
            or any(metadata.get(k) is not False for k in disabled)):
        raise ValueError('Wrong app, version, signing key or update policy in archive')


def feed_body(version, build, archive, signature):
    url = f'{RELEASES}/download/v{version}/{archive.name}'
    return f'''<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>ScreenBridge</title>
    <sparkle:bundleIdentifier>{BUNDLE}</sparkle:bundleIdentifier>
    <item>
      <title>ScreenBridge {version}</title>
      <sparkle:version>{build}</sparkle:version>
      <sparkle:shortVersionString>{version}</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>13.0</sparkle:minimumSystemVersion>
      <enclosure url="{url}" length="{archive.stat().st_size}" type="application/octet-stream" sparkle:edSignature="{signature}"/>
    </item>
  </channel>
</rss>
'''.encode('ascii')


def feed_from_release(path, version):
    # A release editor can change the notes. Only use this copy after verifying it.
    release = json.loads(path.read_text(encoding='utf-8'))
    if not isinstance(release, dict) or release.get('tag_name') != f'v{version}':
        raise ValueError('Unexpected release tag')
    body = release.get('body')
    marker = '<!-- screenbridge-appcast-v1:'
    if not isinstance(body, str) or body.count(marker) != 1:
        raise ValueError('Expected one signed appcast in the release notes')
    match = re.search(r'^<!-- screenbridge-appcast-v1:([A-Za-z0-9+/=]+) -->\r?$', body, re.M)
    if not match or len(match[1]) > 4 * ((MAX_FEED + 2) // 3):
        raise ValueError('Invalid appcast in the release notes')
    data = base64.b64decode(match[1], validate=True)
    if len(data) > MAX_FEED or base64.b64encode(data).decode('ascii') != match[1]:
        raise ValueError('Invalid appcast encoding')
    return data


def verify(feed, archive, version, build, public_key):
    # Sparkle appends a signature comment to the exact signed XML bytes.
    if feed.stat().st_size > MAX_FEED:
        raise ValueError('Unexpected feed size')
    xml, _, trailer = feed.read_bytes().partition(b'<!-- sparkle-signatures:\n')
    signed = re.fullmatch(rb'edSignature: (\S+)\nlength: ([0-9]+)\n-->\n', trailer)
    if not signed or int(signed[2]) != len(xml):
        raise ValueError('Missing or invalid Sparkle signature trailer')
    with tempfile.TemporaryDirectory() as work:
        body = Path(work) / 'feed'
        body.write_bytes(xml)
        verify_signature(body, signed[1].decode('ascii'), public_key)
    # Only deploy the single expected enclosure. Reject other URLs, versions,
    # lengths, extra items or unexpected directives even on signed feeds.
    match = re.search(rb'sparkle:edSignature="([^"]+)"', xml)
    if not match or xml != feed_body(version, build, archive, match[1].decode('ascii')):
        raise ValueError('Feed does not describe this release')
    verify_signature(archive, match[1].decode('ascii'), public_key)
    check_bundle(archive, version, build, public_key)


def sign(tool, path, private_key):
    # Do not put key material in arguments, files, tool logs or inherited env.
    result = subprocess.run([tool, '-f', '-', '-p', '--disable-signing-warning', path],
                            input=(private_key + '\n').encode(), capture_output=True)
    if result.returncode:
        raise ValueError('Sparkle signing failed')
    return result.stdout.decode('ascii').strip()


def checksum(path):
    return f'{hashlib.sha256(path.read_bytes()).hexdigest()}  {path.name}\n'


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--directory', type=Path, required=True)
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument('--tool', type=Path, help='Sparkle sign_update executable')
    mode.add_argument('--verify', action='store_true', help='Only verify with the public key')
    parser.add_argument('--release-json', type=Path, help='Restore the signed feed from a GitHub release after verification')
    args = parser.parse_args()
    if args.release_json and not args.verify:
        parser.error('--release-json requires --verify')
    private_key = os.environ.pop('SPARKLE_PRIVATE_KEY', '').strip()
    version, build = (ROOT / 'VERSION').read_text().splitlines()
    number = r'(?:0|[1-9][0-9]{0,8})'
    if not re.fullmatch(fr'{number}\.{number}\.{number}', version) or not re.fullmatch('[1-9][0-9]*', build):
        raise ValueError('Invalid VERSION')
    public_key = (ROOT / 'Resources/SparklePublicKey.txt').read_text().strip()
    decode(public_key, 32)
    archive = args.directory / f'ScreenBridge-{version}-universal.zip'
    feed = args.directory / 'appcast.xml'
    if args.release_json:
        with tempfile.TemporaryDirectory(dir=args.directory) as work:
            staged = Path(work) / feed.name
            staged.write_bytes(feed_from_release(args.release_json, version))
            verify(staged, archive, version, build, public_key)
            staged.replace(feed)
    elif args.verify:
        verify(feed, archive, version, build, public_key)
    else:
        if not private_key:
            raise ValueError('SPARKLE_PRIVATE_KEY is required to sign releases')
        sums = args.directory / 'SHA256SUMS'
        expected = checksum(archive) + checksum(args.directory / f'ScreenBridge-{version}-source.zip')
        if sums.read_text().splitlines()[:2] != expected.splitlines():
            raise ValueError('Release checksums changed before signing')
        check_bundle(archive, version, build, public_key)
        with tempfile.TemporaryDirectory(dir=args.directory) as work:
            staged = Path(work) / feed.name
            signature = sign(args.tool, archive, private_key)
            decode(signature, 64)
            staged.write_bytes(feed_body(version, build, archive, signature))
            sign(args.tool, staged, private_key)
            verify(staged, archive, version, build, public_key)
            staged.replace(feed)
            manifest = Path(work) / sums.name
            manifest.write_text(expected + checksum(feed))
            manifest.replace(sums)
    print(f'Verified ScreenBridge {version} ({build}) archive and appcast signatures')


if __name__ == '__main__':
    try:
        main()
    except (ValueError, OSError, subprocess.SubprocessError, zipfile.BadZipFile, plistlib.InvalidFileException) as error:
        sys.exit(f'Appcast validation failed: {error}')
