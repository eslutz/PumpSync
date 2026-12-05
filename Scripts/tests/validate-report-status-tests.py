#!/usr/bin/env python3
"""Check when local test results are posted as the PR commit status, using a fake gh."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

source = Path(__file__).resolve().parents[2] / 'Scripts/ios/report-test-status.sh'
with tempfile.TemporaryDirectory(prefix='pumpsync-report-status-') as temporary:
    root = Path(temporary)
    remote, work, tools = root / 'remote.git', root / 'work', root / 'bin'
    tools.mkdir()
    (tools / 'gh').write_text('#!/usr/bin/env python3\nimport json, os, sys\n'
                              'open(os.environ["CAPTURE"], "a").write(json.dumps(sys.argv[1:]) + "\\n")\n')
    (tools / 'gh').chmod(0o755)
    env = {**os.environ, 'PATH': f'{tools}:{os.environ["PATH"]}', 'CAPTURE': str(root / 'calls.jsonl'),
           'GIT_AUTHOR_NAME': 'Fixture', 'GIT_AUTHOR_EMAIL': 'fixture@example.invalid',
           'GIT_COMMITTER_NAME': 'Fixture', 'GIT_COMMITTER_EMAIL': 'fixture@example.invalid'}
    env.pop('PUMPSYNC_REPORT_STATUS', None)
    git = lambda *args: subprocess.run(['git', *args], cwd=work, env=env, check=True, capture_output=True, text=True)
    subprocess.run(['git', 'init', '-q', '--bare', str(remote)], check=True)
    subprocess.run(['git', 'init', '-q', str(work)], check=True)
    (work / 'Scripts/ios').mkdir(parents=True)
    shutil.copyfile(source, work / 'Scripts/ios/report-test-status.sh')
    git('add', '-A'); git('commit', '-qm', 'fixture')
    git('remote', 'add', 'origin', str(remote))
    script = ['/bin/bash', str(work / 'Scripts/ios/report-test-status.sh')]

    def run(*args, extra=None):
        (root / 'calls.jsonl').write_text('')
        result = subprocess.run([*script, *args], cwd=work, env={**env, **(extra or {})}, text=True, capture_output=True)
        assert result.returncode == 0, result
        calls = [json.loads(line) for line in (root / 'calls.jsonl').read_text().splitlines()]
        return result.stdout.strip(), calls, result.stderr

    sha, _, stderr = run('--eligible')
    assert sha == '' and 'push' in stderr, (sha, stderr)
    print('PASS: unpushed commit is not eligible')
    git('push', '-q', 'origin', 'HEAD:refs/heads/main'); git('fetch', '-q', 'origin')
    (work / 'dirty.txt').write_text('change')
    sha, _, stderr = run('--eligible')
    assert sha == '' and 'uncommitted' in stderr, (sha, stderr)
    print('PASS: uncommitted changes are not eligible')
    (work / 'dirty.txt').unlink()
    sha, _, _ = run('--eligible', extra={'PUMPSYNC_REPORT_STATUS': '0'})
    assert sha == ''
    print('PASS: reporting can be turned off')
    head = git('rev-parse', 'HEAD').stdout.strip()
    sha, _, _ = run('--eligible')
    assert sha == head, (sha, head)

    def expected(state, description):
        return [['api', '--method', 'POST', f'repos/{{owner}}/{{repo}}/statuses/{head}', '-f', f'state={state}',
                 '-f', 'context=UI Tests (local)', '-f', f'description={description}']]
    _, calls, _ = run(head, 'success', 'Fixture passed')
    assert calls == expected('success', 'Fixture passed'), calls
    print('PASS: clean pushed commit is reported')
    (work / 'later.txt').write_text('later')
    git('add', '-A'); git('commit', '-qm', 'later')
    _, calls, _ = run(head, 'success', 'Fixture passed')
    assert calls == expected('error', 'Sources changed during the run; rerun on a clean checkout of this commit'), calls
    _, calls, _ = run(head, 'failure', 'Fixture failed')
    assert calls == expected('failure', 'Fixture failed'), calls
    print('PASS: results stay on the tested commit; success is withheld after HEAD moves')
print('Report status checks passed.')
