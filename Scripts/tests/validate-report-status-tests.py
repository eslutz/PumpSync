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

    def report(extra=None):
        (root / 'calls.jsonl').write_text('')
        result = subprocess.run([*script, 'success', 'Fixture passed'], cwd=work, env={**env, **(extra or {})},
                                text=True, capture_output=True)
        assert result.returncode == 0, result
        return [json.loads(line) for line in (root / 'calls.jsonl').read_text().splitlines()], result.stderr

    calls, stderr = report()
    assert calls == [] and 'push' in stderr, (calls, stderr)
    print('PASS: unpushed commit is not reported')
    git('push', '-q', 'origin', 'HEAD:refs/heads/main'); git('fetch', '-q', 'origin')
    (work / 'dirty.txt').write_text('change')
    calls, stderr = report()
    assert calls == [] and 'uncommitted' in stderr, (calls, stderr)
    print('PASS: uncommitted changes are not reported')
    (work / 'dirty.txt').unlink()
    calls, _ = report({'PUMPSYNC_REPORT_STATUS': '0'})
    assert calls == []
    print('PASS: reporting can be turned off')
    calls, _ = report()
    sha = git('rev-parse', 'HEAD').stdout.strip()
    assert calls == [['api', '--method', 'POST', f'repos/{{owner}}/{{repo}}/statuses/{sha}', '-f', 'state=success',
                      '-f', 'context=UI Tests (local)', '-f', 'description=Fixture passed']], calls
    print('PASS: clean pushed commit is reported')
print('Report status checks passed.')
