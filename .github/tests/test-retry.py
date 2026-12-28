"""Run the workflow's real scheduling shell and read-only runner check offline."""
from contextlib import redirect_stdout
import io
import json
import os
from pathlib import Path
import subprocess
import tempfile
from textwrap import dedent
import unittest
from unittest.mock import patch


WORKFLOWS = Path(__file__).resolve().parents[1] / 'workflows'
BUILD = (WORKFLOWS / 'build.yml').read_text()
RETRY = (WORKFLOWS / 'retry.yml').read_text()
POLICY = compile(dedent(RETRY.split('        run: |\n', 1)[1]), 'retry.yml', 'exec')
SCOPE = dedent(BUILD.split('        id: scope\n        run: |\n', 1)[1].split('\n  verify:', 1)[0])
REPO = 'example/ScreenBridge'
UNAVAILABLE = 'The job was not acquired by Runner of type hosted even after multiple attempts'


class ScopeTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        (self.root / 'VERSION').write_text('1.2.3\n45\n')

    def scope(self, event, ref_type='branch', name='main', rejected=False):
        output = self.root / 'output'
        output.write_text('')
        env = dict(PATH=os.environ['PATH'], GITHUB_REF_TYPE=ref_type, GITHUB_REF_NAME=name,
                   GITHUB_EVENT_NAME=event, GITHUB_OUTPUT=str(output))
        result = subprocess.run(['bash', '-eu', '-c', SCOPE], cwd=self.root, env=env,
                                capture_output=True, text=True)
        self.assertEqual(result.returncode != 0, rejected, result.stderr)
        return output.read_text().strip()

    def test_pushes_manual_checks_and_tags(self):
        for branch in ['main', 'feature', 'v1.2.3']:
            self.assertEqual(self.scope('push', name=branch), 'mac=none')
        self.assertEqual(self.scope('workflow_dispatch'), 'mac=full')
        self.assertEqual(self.scope('push', 'tag', 'v1.2.3'), 'mac=full')
        self.assertEqual(self.scope('push', 'tag', 'v1.2.2', rejected=True), '')

    def test_pull_request_diff_against_first_parent(self):
        def git(*args):
            subprocess.run(['git', '-c', 'user.name=CI', '-c', 'user.email=ci@example.invalid',
                            '-c', 'commit.gpgSign=false', '-c', 'core.hooksPath=/dev/null', *args],
                           cwd=self.root, check=True, capture_output=True,
                           env=dict(PATH=os.environ['PATH'], HOME=str(self.root), GIT_CONFIG_NOSYSTEM='1'))

        git('init', '-q')
        for path, expected in [('README.md', 'test'), ('site/template.html', 'none'),
                               ('docs/guide.md', 'none'), ('scripts/render-site.py', 'none'),
                               ('Sources/Example.swift', 'test'), ('Package.swift', 'test')]:
            with self.subTest(path=path):
                file = self.root / path
                file.parent.mkdir(parents=True, exist_ok=True)
                file.write_text('changed\n')
                git('add', path)
                git('commit', '-qm', 'fixture')
                # If HEAD has no parent, keep the Mac tests as a safe default.
                self.assertEqual(self.scope('pull_request'), 'mac=' + expected)


class CapacityTests(unittest.TestCase):
    def setUp(self):
        self.job = dict(name='verify', id=21, status='completed', conclusion='cancelled',
                        check_run_url=f'https://api.github.com/repos/{REPO}/check-runs/31',
                        steps=[], runner_id=0, runner_name='', labels=['macos-15-intel'])
        self.notes = [dict(annotation_level='failure', message=UNAVAILABLE),
                      dict(annotation_level='notice', message='Capacity constraints')]
        self.jobs = [dict(name='checks'), self.job]
        self.calls = []

    def execute(self, target='verify', accepted=False, delay=False):
        responses = {'actions/runs/11/attempts/2/jobs': dict(jobs=self.jobs),
                     'check-runs/31/annotations': self.notes}

        def read(command):
            api = f'repos/{REPO}/'
            self.assertEqual(command[:2], ['gh', 'api'])
            self.assertEqual(len(command), 3)
            self.assertTrue(command[2].startswith(api))
            self.calls.append(command[2])
            if delay and len(self.calls) == 2:
                return '[]'
            return json.dumps(responses[command[2][len(api):]])

        with tempfile.TemporaryDirectory() as tmp:
            output = Path(tmp) / 'output'
            output.touch()
            env = dict(GITHUB_REPOSITORY=REPO, GITHUB_RUN_ID='11', GITHUB_RUN_ATTEMPT='2',
                       GITHUB_API_URL='https://api.github.com',
                       TARGET=target, GITHUB_OUTPUT=str(output))
            with patch.dict(os.environ, env), redirect_stdout(io.StringIO()), patch('time.sleep'), \
                    patch('subprocess.check_output', side_effect=read):
                if accepted:
                    exec(POLICY, {})
                else:
                    with self.assertRaises(SystemExit):
                        exec(POLICY, {})
            self.assertEqual(output.read_text(), 'retry=true\n' if accepted else '')

    def test_unassigned_verification_and_signing(self):
        for name in ('verify', 'sign'):
            for result in ('cancelled', 'failure'):
                with self.subTest(name=name, result=result):
                    self.job.update(name=name, conclusion=result)
                    self.execute(name, accepted=True)

    def test_no_retry_for_a_started_job_or_a_different_result(self):
        for changes in [dict(runner_id=1), dict(runner_name='hosted'), dict(conclusion='timed_out'),
                        dict(conclusion='success'), dict(status='in_progress'), dict(labels=['ubuntu-latest']),
                        dict(steps=[dict(name='swift test', conclusion='failure')])]:
            with self.subTest(changes=changes), patch.dict(self.job, changes):
                self.execute()
        self.assertFalse(any('annotations' in call for call in self.calls))

    def test_reject_missing_ambiguous_or_unrelated_jobs(self):
        self.execute('publish')
        self.execute('website')
        self.execute('sign')
        self.jobs.append(self.job.copy())
        self.execute()

    def test_require_unambiguous_capacity_evidence(self):
        self.notes.append(dict(annotation_level='failure', message='Build failed'))
        self.execute()
        self.notes.pop(0)
        self.execute()
        self.notes.clear()
        self.execute()

    def test_delayed_annotations_and_untrusted_urls(self):
        self.execute(accepted=True, delay=True)
        self.assertEqual(len(self.calls), 3)
        for url in ('https://example.com/31', self.job['check_run_url'] + '/other'):
            with patch.dict(self.job, check_run_url=url):
                self.execute()

    def test_retry_is_read_only_and_backups_use_identical_steps(self):
        self.assertIn('workflow_call:', RETRY)
        self.assertNotIn('workflow_run:', RETRY)
        self.assertNotIn('write', RETRY.split('jobs:', 1)[0])
        self.assertNotIn('uses:', RETRY)
        self.assertNotIn('${{', RETRY.split('        run: |\n', 1)[1])
        self.assertEqual(BUILD.count('uses: ./.github/workflows/retry.yml'), 2)
        for name, anchor in [('verify', 'build'), ('sign', 'sign')]:
            with self.subTest(job=name):
                backup = BUILD.split(f'\n  {name}_backup:', 1)[1].split('\n\n  ', 1)[0]
                self.assertIn(f'needs.check_{name}_capacity.outputs.retry == \'true\'', backup)
                self.assertIn(f'steps: *{anchor}-steps', backup)
                self.assertNotIn('continue-on-error', backup)
                for job in (name, name + '_backup'):
                    self.assertIn(f"needs.{job}.result == 'success' && needs.{job}.outputs.complete == 'true'", BUILD)
        self.assertEqual(BUILD.count('environment: release-signing'), 2)
        self.assertIn('test "$GITHUB_TRIGGERING_ACTOR" = "$GITHUB_REPOSITORY_OWNER"', BUILD)


if __name__ == '__main__':
    unittest.main()
