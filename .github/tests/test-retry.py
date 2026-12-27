"""Run the exact inline workflow code offline with a fake GitHub event and API."""
import copy
import json
import os
from pathlib import Path
from textwrap import dedent
import unittest
from unittest.mock import mock_open, patch


WORKFLOWS = Path(__file__).resolve().parents[1] / 'workflows'
WORKFLOW = (WORKFLOWS / 'retry.yml').read_text()
POLICY = compile(dedent(WORKFLOW.split('        run: |\n', 1)[1]), 'retry.yml', 'exec')
REPO = 'example/ScreenBridge'
BASE = f'repos/{REPO}/'


class RetryTests(unittest.TestCase):
    def setUp(self):
        self.event = dict(id=11, event='push', head_branch='main', head_repository={'full_name': REPO},
                          path='.github/workflows/build.yml', status='completed', conclusion='failure',
                          run_attempt=1, head_sha='abc')
        self.latest = copy.deepcopy(self.event)
        self.step = dict(name='Test CI retry policy (refs/heads/main)', conclusion='success')
        self.checks = dict(name='checks', conclusion='success', steps=[self.step])
        self.verify = dict(name='verify', id=21, conclusion='cancelled', steps=[], runner_id=0, runner_name='')
        self.publish = dict(name='publish', conclusion='skipped')
        self.notes = [
            dict(annotation_level='failure',
                 message='The job was not acquired by Runner of type hosted even after multiple attempts'),
            dict(annotation_level='notice', message='Capacity constraints'),
        ]
        self.responses = {
            'actions/runs/11/attempts/1/jobs': dict(jobs=[self.verify, self.checks, self.publish]),
            'check-runs/21/annotations': self.notes,
            'git/ref/heads/main': {'object': {'sha': 'abc'}},
            'actions/runs/11': self.latest,
        }

    def execute(self):
        def read(command):
            self.assertEqual(command[:2], ['gh', 'api'])
            self.assertTrue(command[2].startswith(BASE))
            return json.dumps(self.responses[command[2][len(BASE):]])

        data = json.dumps({'workflow_run': self.event})
        with patch.dict(os.environ, GITHUB_REPOSITORY=REPO, GITHUB_EVENT_PATH='event.json'), \
                patch('builtins.open', mock_open(read_data=data)), patch('builtins.print'), \
                patch('subprocess.check_output', side_effect=read), patch('subprocess.run') as post:
            exec(POLICY, {})
        return post

    def test_first_unassigned_verify_job_only(self):
        for result in ('cancelled', 'failure'):
            self.verify['conclusion'] = result
            self.execute().assert_called_once_with(
                ['gh', 'api', '--method', 'POST', BASE + 'actions/jobs/21/rerun'], check=True)

    def test_unrelated_events_and_superseded_attempts(self):
        for changes in [dict(event='pull_request'), dict(event='workflow_dispatch'),
                        dict(head_branch='v0.5.0'), dict(head_branch='dev'),
                        dict(head_repository={'full_name': 'someone/fork'}),
                        dict(path='.github/workflows/pages.yml'), dict(conclusion='cancelled'),
                        dict(status='in_progress'), dict(run_attempt=2), dict(head_sha='old')]:
            for run in (self.event, self.latest):
                with self.subTest(changes=changes), patch.dict(run, changes):
                    self.execute().assert_not_called()
        self.responses['git/ref/heads/main']['object']['sha'] = 'newer'
        self.execute().assert_not_called()

    def test_no_tag_or_deployment_retries(self):
        for job, changes in [
            (self.step, dict(name='Test CI retry policy (refs/tags/main)')),
            (self.step, dict(conclusion='skipped')),
            (self.checks, dict(conclusion='failure')), (self.checks, dict(steps=[])),
            (self.publish, dict(conclusion='failure')), (self.publish, dict(conclusion='success')),
            (self.verify, dict(name='website')),
        ]:
            with self.subTest(changes=changes), patch.dict(job, changes):
                self.execute().assert_not_called()

    def test_real_build_errors_or_missing_infrastructure_evidence(self):
        for changes in [dict(runner_id=1), dict(runner_name='hosted'), dict(conclusion='timed_out'),
                        dict(steps=[dict(name='swift test', conclusion='failure')])]:
            with self.subTest(changes=changes), patch.dict(self.verify, changes):
                self.execute().assert_not_called()
        self.notes.append(dict(annotation_level='failure', message='Build failed'))
        self.execute().assert_not_called()
        self.notes.pop(0)
        self.execute().assert_not_called()
        self.notes.clear()
        self.execute().assert_not_called()

    def test_branch_evidence_and_isolated_runner(self):
        self.assertIn('Test CI retry policy (${{ github.ref }})', (WORKFLOWS / 'build.yml').read_text())
        self.assertNotIn('uses:', WORKFLOW)
        self.assertNotIn('${{', WORKFLOW.split('        run: |\n', 1)[1])


if __name__ == '__main__':
    unittest.main()
