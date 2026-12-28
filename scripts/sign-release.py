"""Sign only the outer Mac app before Sparkle signs the final ZIP and feed."""
import argparse
import base64
import hashlib
import os
from pathlib import Path
import plistlib
import re
import runpy
import secrets
import shlex
import stat
import subprocess
import sys
import tempfile
import zipfile

ROOT = Path(__file__).resolve().parents[1]
FEED = runpy.run_path(str(ROOT / 'scripts/sign-appcast.py'))
BUNDLE = FEED['BUNDLE']
ARCHES = {'arm64', 'x86_64'}
APP = 'ScreenBridge.app'


def run(*args, data=None):
    result = subprocess.run(args, input=data, capture_output=True)
    if result.returncode:
        # Never print command arguments or raw tool output from a signing job.
        tool = Path(args[0]).name
        action = args[1] if tool in ('security', 'codesign', 'openssl', 'git', 'ditto', 'lipo') else ''
        hints = (b'errSecInternalComponent', b'User interaction is not allowed',
                 b'no identity found', b'no such identity', b'item could not be found',
                 b'Mac verify error', b'not signed at all',
                 b'invalid signature', b'invalid or unsupported format')
        reason = next((s.decode() for s in hints if s.lower() in result.stderr.lower()), '')
        raise ValueError(f'{tool} {action} failed ({result.returncode}) {reason}'.strip())
    return result.stdout


def unpack(archive, dest):
    # Only Sparkle's framework links are expected. Never extract through a link.
    with zipfile.ZipFile(archive) as z:
        names = set()
        links = set()
        framework = Path(APP) / 'Contents/Frameworks/Sparkle.framework'
        for entry in z.infolist():
            name = Path(entry.filename)
            if not name.parts or name.parts[0] != APP or '..' in name.parts or name in names:
                raise ValueError('Unexpected archive layout')
            names.add(name)
            if stat.S_ISLNK(entry.external_attr >> 16):
                if name == framework / 'Versions/Current':
                    target = 'B'
                elif name.parent == framework:
                    target = f'Versions/Current/{name.name}'
                else:
                    raise ValueError('Unexpected link in app')
                if z.read(entry) != target.encode():
                    raise ValueError('Unexpected framework link')
                links.add(name)
        if any(links.intersection(path.parents) for path in names):
            raise ValueError('Unexpected entry under a symlink')
    run('/usr/bin/ditto', '-x', '-k', archive, dest)
    app = dest / APP
    run('/usr/bin/codesign', '--verify', '--deep', '--strict', '--all-architectures', app)
    contents = app / 'Contents'
    info = plistlib.loads((contents / 'Info.plist').read_bytes())
    if (info.get('CFBundleExecutable') != 'ScreenBridge'
            or info.get('ScreenBridgeCommit') != run('git', 'rev-parse', 'HEAD').decode().strip()):
        raise ValueError('Unexpected executable or source revision')
    if set(run('/usr/bin/lipo', '-archs', contents / 'MacOS/ScreenBridge').decode().split()) != ARCHES:
        raise ValueError('Expected a universal executable')
    framework = contents / 'Frameworks/Sparkle.framework'
    for helper in ['Autoupdate', 'Updater.app/Contents/MacOS/Updater']:
        if not os.access(framework / helper, os.X_OK):
            raise ValueError('Incomplete Sparkle framework')
    return app


def fingerprint(der, expected):
    if hashlib.sha256(der).hexdigest() != expected:
        raise ValueError('Certificate does not match the pinned release identity')
    # codesign uses SHA-1 for its certificate selector and default designated requirement.
    return hashlib.sha1(der).hexdigest()


def verify_identity(app, pin):
    for arch in sorted(ARCHES):
        prefix = app.parent / f'leaf-{arch}-'
        result = subprocess.run(['/usr/bin/codesign', '-d', '-r-', '--arch', arch,
                                 f'--extract-certificates={prefix}', app],
                                capture_output=True, text=True)
        leaf = Path(f'{prefix}0')
        if result.returncode or not leaf.is_file():
            raise ValueError(f'Missing signing certificate for {arch}')
        selector = fingerprint(leaf.read_bytes(), pin)
        expected = f'designated => identifier "{BUNDLE}" and certificate leaf = H"{selector}"'
        if expected not in (result.stdout + result.stderr).splitlines():
            raise ValueError('Unexpected designated requirement')


def sign_app(app, pin, encoded, password):
    if not encoded or not password:
        raise ValueError('Missing release signing credentials')
    with tempfile.TemporaryDirectory() as tmp:
        folder = Path(tmp)
        p12 = folder / 'identity.p12'
        p12.write_bytes(base64.b64decode(encoded, validate=True))
        # Only OpenSSL receives the archive password, via standard input.
        pem = run('/usr/bin/openssl', 'pkcs12', '-in', p12, '-nodes', '-passin', 'stdin',
                  data=(password + '\n').encode())
        p12.unlink()
        cert = run('/usr/bin/openssl', 'x509', '-outform', 'der', data=pem)
        selector = fingerprint(cert, pin)
        run('/usr/bin/openssl', 'x509', '-inform', 'der', '-checkend', '0', '-noout', data=cert)
        keychain = folder / 'temporary.keychain-db'
        unlock = secrets.token_hex(32)
        identity = folder / 'identity.pem'
        identity.write_bytes(pem)
        security = '/usr/bin/security'
        search = (security, 'list-keychains', '-d', 'user')
        original = shlex.split(run(*search).decode())
        try:
            run(security, 'create-keychain', '-p', unlock, keychain)
            run(security, 'set-keychain-settings', '-lut', '3600', keychain)
            run(security, 'unlock-keychain', '-p', unlock, keychain)
            run(security, 'import', identity, '-k', keychain, '-f', 'pemseq', '-x',
                '-T', '/usr/bin/codesign')
            identity.unlink()
            if selector.upper().encode() not in run(security, 'find-identity', '-p', 'codesigning', keychain).upper():
                raise ValueError('Imported release identity not found in the temporary keychain')
            run(security, 'set-key-partition-list', '-S', 'apple-tool:,apple:,codesign:',
                '-s', '-k', unlock, keychain)
            # On hosted macOS 15, codesign also needs the search list even with --keychain.
            run(*search, '-s', keychain, *original)
            run('/usr/bin/codesign', '--force', '--timestamp=none', '--keychain', keychain,
                '--sign', selector, app)
        finally:
            if keychain.exists():
                try:
                    run(*search, '-s', *original)
                finally:
                    run(security, 'delete-keychain', keychain)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--directory', type=Path, required=True)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument('--verify', action='store_true', help='Check the internal release and manifest')
    mode.add_argument('--verify-download', action='store_true', help='Check the public ZIP at its tagged revision')
    args = parser.parse_args()
    encoded = os.environ.pop('SCREENBRIDGE_SIGNING_P12', '')
    password = os.environ.pop('SCREENBRIDGE_SIGNING_PASSWORD', '')
    os.environ.pop('SPARKLE_PRIVATE_KEY', None)
    version, build = (ROOT / 'VERSION').read_text().splitlines()
    if not re.fullmatch(r'\d+\.\d+\.\d+', version) or not build.isdecimal():
        raise ValueError('Invalid release version')
    public = (ROOT / 'Resources/SparklePublicKey.txt').read_text().strip()
    pin = (ROOT / 'Resources/ReleaseSigning.sha256').read_text().strip()
    archive = args.directory / f'ScreenBridge-{version}-universal.zip'
    source = args.directory / f'ScreenBridge-{version}-source.zip'
    sums = args.directory / 'SHA256SUMS'
    checksum = FEED['checksum']
    if not args.verify_download:
        expected = checksum(archive) + checksum(source)
        if sums.read_text().splitlines()[:2] != expected.splitlines():
            raise ValueError('Release checksums changed')
    FEED['check_bundle'](archive, version, build, public)
    with tempfile.TemporaryDirectory(dir=args.directory) as tmp:
        work = Path(tmp)
        app = unpack(archive, work / 'input')
        if args.verify or args.verify_download:
            verify_identity(app, pin)
        else:
            if sums.read_text() != expected or (args.directory / 'appcast.xml').exists():
                raise ValueError('Expected an unsigned release without an appcast')
            sign_app(app, pin, encoded, password)
            staged = work / archive.name
            run('/usr/bin/ditto', '-c', '-k', '--norsrc', '--noextattr', '--keepParent', app, staged)
            FEED['check_bundle'](staged, version, build, public)
            verify_identity(unpack(staged, work / 'output'), pin)
            manifest = work / sums.name
            manifest.write_text(checksum(staged) + checksum(source))
            staged.replace(archive)
            manifest.replace(sums)
    print(f'Verified ScreenBridge {version} release identity on arm64 and x86_64')


if __name__ == '__main__':
    try:
        main()
    except (OSError, ValueError, subprocess.SubprocessError, zipfile.BadZipFile) as error:
        sys.exit(f'Release identity check failed: {error}')
