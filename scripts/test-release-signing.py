"""Exercise the macOS release signer on a copy with a disposable identity."""
import argparse
import base64
import hashlib
import os
from pathlib import Path
import secrets
import shutil
import subprocess
import sys
import tempfile


ROOT = Path(__file__).resolve().parents[1]


def identity(work, env):
    (work / 'cert.cnf').write_text("""[req]
prompt = no
distinguished_name = name
x509_extensions = signing
[name]
CN = ScreenBridge Build Test
[signing]
basicConstraints = critical,CA:FALSE
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
subjectKeyIdentifier = hash
""")

    def openssl(*args, data=b''):
        return subprocess.check_output(['/usr/bin/openssl', *args], cwd=work, env=env,
                                       input=data, stderr=subprocess.PIPE)

    openssl('req', '-newkey', 'rsa:2048', '-nodes', '-x509', '-sha256', '-days', '1',
            '-config', 'cert.cnf', '-keyout', 'key.pem', '-out', 'cert.pem')
    cert = openssl('x509', '-in', 'cert.pem', '-outform', 'DER')
    password = secrets.token_hex(24)
    p12 = openssl('pkcs12', '-export', '-inkey', 'key.pem', '-in', 'cert.pem',
                  '-name', 'ScreenBridge Build Test', '-passout', 'stdin',
                  data=(password + '\n').encode())
    return hashlib.sha256(cert).hexdigest(), base64.b64encode(p12).decode(), password


def test(directory, work):
    (work / 'scripts').mkdir()
    (work / 'Resources').mkdir()
    for path in ('VERSION', 'Resources/SparklePublicKey.txt', 'scripts/sign-release.py', 'scripts/sign-appcast.py'):
        shutil.copyfile(ROOT / path, work / path)
    version = (work / 'VERSION').read_text().splitlines()[0]
    release = work / 'release'
    release.mkdir()
    app = release / f'ScreenBridge-{version}-universal.zip'
    source = release / f'ScreenBridge-{version}-source.zip'
    sums = release / 'SHA256SUMS'
    for path in (app, source, sums):
        shutil.copyfile(directory / path.name, path)
    original = [p.read_bytes() for p in (app, source, sums)]

    # Never inherit credentials, including those of a real release job.
    env = {'PATH': '/usr/bin:/bin:/usr/sbin:/sbin', 'HOME': os.environ['HOME'], 'TMPDIR': str(work) + '/'}
    fingerprint, p12, password = identity(work, env)
    pin = work / 'Resources/ReleaseSigning.sha256'
    wrong = hashlib.sha256(b'other certificate').hexdigest()

    def run(case, *, verify=False, download=False, provide_key=False, reject=None):
        args = [sys.executable, '-I', work / 'scripts/sign-release.py', '--directory', release]
        child = env.copy()
        if verify:
            args.append('--verify')
        elif download:
            args.append('--verify-download')
        elif provide_key:
            child.update(SCREENBRIDGE_SIGNING_P12=p12, SCREENBRIDGE_SIGNING_PASSWORD=password)
        search = ['/usr/bin/security', 'list-keychains', '-d', 'user']
        before = subprocess.check_output(search, env=env)
        result = subprocess.run(args, cwd=ROOT, env=child, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        if before != subprocess.check_output(search, env=env) or list(work.rglob('*.keychain-db')):
            raise RuntimeError(f'{case} left temporary keychain state behind')
        if any(value in result.stdout for value in (p12[:64].encode(), password.encode(), b'PRIVATE KEY-----')):
            raise RuntimeError(f'{case} leaked signing material')
        if reject is None and not result.returncode:
            return
        message = next((line for line in result.stdout.decode(errors='replace').splitlines()
                        if line.startswith('Release identity check failed: ')), 'No signer diagnostic')
        if reject is None or not result.returncode or reject not in message:
            raise RuntimeError(f'{case} returned unexpected status {result.returncode}: {message}')

    pin.write_text(fingerprint + '\n')
    run('missing credentials', reject='Missing release signing credentials')
    run('ad hoc archive', verify=True, reject='Missing signing certificate')
    pin.write_text(wrong + '\n')
    run('wrong signing identity', provide_key=True, reject='Certificate does not match')
    if [p.read_bytes() for p in (app, source, sums)] != original:
        raise RuntimeError('A rejected signing attempt modified the release')

    pin.write_text(fingerprint + '\n')
    run('sign', provide_key=True)
    run('verify', verify=True)
    pin.write_text(wrong + '\n')
    run('wrong verification identity', verify=True, reject='Certificate does not match')
    if app.read_bytes() == original[0] or source.read_bytes() != original[1]:
        raise RuntimeError('Only the application ZIP should have changed')
    expected = [f'{hashlib.sha256(p.read_bytes()).hexdigest()}  {p.name}' for p in (app, source)]
    if sums.read_text().splitlines() != expected:
        raise RuntimeError('Checksums do not match the final archives')
    source.unlink()
    sums.unlink()
    run('wrong public certificate', download=True, reject='Certificate does not match')
    pin.write_text(fingerprint + '\n')
    run('standalone public download', download=True)
    print('Release signing and rejection checks passed with a disposable certificate')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--directory', type=Path, required=True)
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix='release-signing-test.') as tmp:
        test(args.directory, Path(tmp))
