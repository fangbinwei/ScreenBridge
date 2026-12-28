"""Exercise the actual publication commands in isolation, without network or credentials."""
import hashlib
import json
import os
from pathlib import Path
import runpy
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[2]
READ_FEED = runpy.run_path(str(ROOT / 'scripts/sign-appcast.py'))['feed_from_release']


def commands(path, step):
    workflow = (ROOT / path).read_text().split('- name: ' + step + '\n', 1)[1]
    lines = workflow.split('run: |\n', 1)[1].splitlines()
    indent = len(lines[0]) - len(lines[0].lstrip())
    end = next((i for i, line in enumerate(lines) if line and not line.startswith(' ' * indent)), len(lines))
    return '\n'.join(line[indent:] for line in lines[:end])


PUBLISH = commands('.github/workflows/build.yml', 'Publish the universal Mac download')
RESTORE = commands('.github/actions/deploy-pages/action.yml', 'Authenticate the published appcast and its exact GitHub download')
REPO = 'fangbinwei/ScreenBridge'


class ReleaseTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.feed = self.root / 'appcast.xml'
        self.feed.write_bytes(b'<rss>test</rss>\n<!-- signed -->\n')
        self.app = self.root / 'ScreenBridge-1.2.3-universal.zip'
        self.app.write_bytes(b'example')
        (self.root / 'SHA256SUMS').write_text(''.join(
            f'{hashlib.sha256(p.read_bytes()).hexdigest()}  {p.name}\n' for p in (self.app, self.feed)))

    def shell(self, script, tag='v1.2.3'):
        env = dict(PATH=os.environ['PATH'], GH_REPO=REPO, GITHUB_REF_NAME=tag,
                   RELEASE_TAG=tag, RUNNER_TEMP=str(self.root))
        return subprocess.run(['bash', '-eu', '-o', 'pipefail', '-c', script],
                              cwd=self.root, env=env, capture_output=True, text=True)

    def test_public_attachment_and_feed_roundtrip(self):
        result = self.shell("gh() { printf '%s\\n' \"$@\" > invocation; }\n" + PUBLISH)
        self.assertEqual(result.returncode, 0, result.stderr)
        args = (self.root / 'invocation').read_text().splitlines()
        self.assertEqual(args[:4], ['release', 'create', 'v1.2.3', '--verify-tag'])
        self.assertEqual(args[args.index('--notes-file') + 2:], [self.app.name])
        body = (self.root / args[args.index('--notes-file') + 1]).read_text()
        self.assertIn(f'https://github.com/{REPO}/releases/download/v1.2.3/{self.app.name}', body)
        self.assertNotIn('SHA256SUMS', body)
        self.assertNotIn('-source.zip', body)
        release = self.root / 'release.json'
        release.write_text(json.dumps(dict(tag_name='v1.2.3', body=body)))
        self.assertEqual(READ_FEED(release, '1.2.3'), self.feed.read_bytes())

    def test_checksums_block_corrupt_upload(self):
        self.app.write_bytes(b'changed')
        result = self.shell('gh() { touch uploaded; }\n' + PUBLISH)
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse((self.root / 'uploaded').exists())

    def test_pages_chooses_matching_feed_source(self):
        # Simulate the tools only to inspect their arguments. The OpenSSL tests
        # exercise the actual verifier with signed, corrupt and missing metadata.
        stub = """
gh() { echo "$@" >> downloads; }
python3() { echo "$@" > verify; cp appcast.xml "$RUNNER_TEMP/update/appcast.xml"; }
mkdir -p dist/pages
"""
        for tag in ('v0.6.0', 'v0.6.1', 'v0.6.2', 'v0.6.3', 'v1.2.3'):
            with self.subTest(tag=tag):
                downloads = self.root / 'downloads'
                downloads.write_text('')
                result = self.shell(stub + RESTORE, tag)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertIn(f'-p ScreenBridge-{tag[1:]}-universal.zip', downloads.read_text())
                modern = tag in ('v0.6.3', 'v1.2.3')
                self.assertEqual('-p appcast.xml' in downloads.read_text(), not modern)
                verify = (self.root / 'verify').read_text()
                self.assertIn('scripts/sign-appcast.py --verify', verify)
                self.assertEqual('--release-json' in verify, modern)


if __name__ == '__main__':
    unittest.main()
