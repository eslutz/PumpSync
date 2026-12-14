#!/usr/bin/env python3
"""Exercise the real wrapper with isolated tools, including macOS Bash 3.2."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

source = Path(__file__).resolve().parents[2] / 'Scripts/ios/run-tests.sh'
with tempfile.TemporaryDirectory(prefix='pumpsync-test-runner-') as temporary:
    root = Path(temporary)
    scripts = root / 'Scripts/ios'
    scripts.mkdir(parents=True)
    shutil.copyfile(source, scripts / 'run-tests.sh')
    shutil.copyfile(source.parents[1] / 'validate-swift.sh', scripts.parent / 'validate-swift.sh')
    tools = root / 'bin'
    tools.mkdir()
    (tools / 'xcodegen').write_text('#!/bin/bash\nexit 0\n')
    (tools / 'xcodebuild').write_text('''#!/usr/bin/env python3
import json, os, sys
from pathlib import Path
Path(os.environ['CAPTURE']).write_text(json.dumps(sys.argv[1:]))
print(os.environ.get('FAKE_OUTPUT', 'Tests passed'))
sys.exit(int(os.environ.get('FAKE_STATUS', '0')) if sys.argv[1:2] == ['test'] else 0)
''')
    (tools / 'xcrun').write_text("""#!/bin/bash
printf 'Apple Swift version %s (fixture)\\n' "${FAKE_SWIFT_VERSION:-6.4.2}"
""")
    for tool in tools.iterdir():
        tool.chmod(0o755)
    base = os.environ.copy()
    for key in ['PUMPSYNC_DERIVED_DATA_PATH', 'FAKE_OUTPUT', 'FAKE_STATUS', 'FAKE_RESTORE']:
        base.pop(key, None)
    base.update(PATH=f'{tools}:{base["PATH"]}', CAPTURE=str(root / 'args.json'),
                PUMPSYNC_TEST_LOG=str(root / 'test.log'),
                PUMPSYNC_TEST_DESTINATION='platform=iOS Simulator,id=fixture')
    prefix = ['test', '-project', 'PumpSync.xcodeproj', '-scheme', 'PumpSync',
              '-destination', base['PUMPSYNC_TEST_DESTINATION']]
    # Local checks stay on the reviewed runtime even when a beta is installed.
    local = base.copy()
    local.pop('PUMPSYNC_TEST_DESTINATION')
    result = subprocess.run(['/bin/bash', str(scripts / 'run-tests.sh'), '-only-testing:PumpSyncTests'],
                            env=local, text=True, capture_output=True)
    assert result.returncode == 0, (result.stdout, result.stderr)
    actual = json.loads((root / 'args.json').read_text())
    assert actual == prefix[:-1] + ['platform=iOS Simulator,name=iPhone 17,OS=27.2',
                                    '-only-testing:PumpSyncTests'], actual
    print('PASS: routine local tests use iOS 27.2')
    cases = [
        ('no optional arguments', {}, [], [], 0),
        ('empty optional path', {'PUMPSYNC_DERIVED_DATA_PATH': ''}, [], [], 0),
        ('CI CLI path', {}, ['-jobs', '1', '-derivedDataPath', '.DerivedData'],
         ['-jobs', '1', '-derivedDataPath', '.DerivedData'], 0),
        ('environment path with spaces', {'PUMPSYNC_DERIVED_DATA_PATH': '/tmp/derived data'},
         ['-resultBundlePath', '/tmp/result bundle'],
         ['-derivedDataPath', '/tmp/derived data', '-resultBundlePath', '/tmp/result bundle'], 0),
        ('test failure propagated', {'FAKE_STATUS': '65'}, [], [], 65),
        ('warnings rejected', {'FAKE_OUTPUT': 'warning: fixture'}, [], [], 1),
    ]
    for name, extra, arguments, expected, status in cases:
        result = subprocess.run(['/bin/bash', str(scripts / 'run-tests.sh'), *arguments],
                                env={**base, **extra}, text=True, capture_output=True)
        assert result.returncode == status, (name, result.returncode, result.stdout, result.stderr)
        actual = json.loads((root / 'args.json').read_text())
        assert actual == prefix + expected, (name, actual)
        print(f'PASS: {name}')
    for version in ('6.3.3', '6.5.0'):
        result = subprocess.run(['/bin/bash', str(scripts / 'run-tests.sh')],
                                env={**base, 'FAKE_SWIFT_VERSION': version}, text=True, capture_output=True)
        assert result.returncode == 1 and 'Swift 6.4 compiler' in result.stderr, (version, result)
        print(f'PASS: reject Swift {version}')
    # Regeneration can add a new shared scheme without modifying any tracked file.
    check = scripts.parent / 'validate-generated-project.sh'
    shutil.copyfile(source.parents[1] / check.name, check)
    project = root / 'PumpSync.xcodeproj'
    schemes = project / 'xcshareddata/xcschemes'
    schemes.mkdir(parents=True)
    tracked = project / 'project.pbxproj'
    tracked.write_text('committed project\n')
    subprocess.run(['git', 'init', '--quiet'], cwd=root, check=True)
    subprocess.run(['git', 'add', 'PumpSync.xcodeproj'], cwd=root, check=True)

    def check_project(expected):
        result = subprocess.run(['sh', str(check)], cwd=root, env=base, text=True, capture_output=True)
        assert result.returncode == expected, (result.returncode, result.stdout, result.stderr)
        return result.stdout + result.stderr

    check_project(0)
    tracked.write_text('stale project\n')
    assert 'project.pbxproj' in check_project(1)
    tracked.write_text('committed project\n')
    (schemes / 'Missing Scheme.xcscheme').write_text('generated\n')
    assert 'Missing Scheme.xcscheme' in check_project(1)
    print('PASS: detect changed projects and missing generated schemes')

    # Run the actual selector with synthetic simctl JSON. The boot boundary
    # intentionally exits so this test can never boot or modify a simulator.
    shutil.copyfile(source.with_name('test-session.sh'), scripts / 'test-session.sh')
    preflight = scripts / 'run-full-tests.sh'
    shutil.copyfile(source.with_name(preflight.name), preflight)
    shutil.copyfile(source.with_name('select-compact-simulator.sh'), scripts / 'select-compact-simulator.sh')
    (tools / 'xcrun').write_text('''#!/usr/bin/env python3
import json, os, sys
args = sys.argv[1:]
if args == ['swiftc', '--version']:
    print('Apple Swift version 6.4.2 (fixture)')
    sys.exit(0)
with open(os.environ['SIM_CALLS'], 'a') as calls:
    print(json.dumps(args), file=calls)
if args == ['simctl', 'list', 'runtimes', 'available', '--json']:
    print(json.dumps({'runtimes': [{'identifier': os.environ['RUNTIME'], 'name': 'iOS 27.0',
                                    'isAvailable': True, 'buildversion': 'fixture'}]}))
elif args == ['simctl', 'list', 'devices', 'available', '--json']:
    print(os.environ['DEVICE_LIST'])
elif args[:2] == ['simctl', 'create']:
    print('new-device')
elif args[:2] == ['simctl', 'bootstatus']:
    sys.exit(42)
else:
    sys.exit(1)
''')
    (tools / 'xcrun').chmod(0o755)
    runtime = 'com.apple.CoreSimulator.SimRuntime.iOS-27-0'
    model = 'com.apple.CoreSimulator.SimDeviceType.iPhone-SE-3rd-generation'
    stock_name = 'iPhone SE (3rd generation)'
    stock = dict(name=stock_name, udid='stock', isAvailable=True,
                 deviceTypeIdentifier=model, state='Shutdown')
    booted = {**stock, 'state': 'Booted', 'udid': 'booted-stock'}
    renamed = {**booted, 'name': 'Another name', 'udid': 'renamed'}
    for name, inventory, selected, create in [
        ('prefer booted stock simulator', [renamed, stock, booted], 'booted-stock', False),
        ('prefer stock name over renamed device', [renamed, stock], 'stock', False),
        ('reuse renamed model', [renamed], 'renamed', False),
        ('create missing model on required runtime', [{**stock, 'isAvailable': False},
                                                      {**stock, 'deviceTypeIdentifier': 'iPad'}], 'new-device', True),
    ]:
        calls_file = root / 'sim-calls.jsonl'
        calls_file.write_text('')
        inventory_by_runtime = {'devices': {runtime: inventory, 'other-runtime': [booted]}}
        env = {**base, 'FAKE_OUTPUT': 'Xcode 27.2', 'RUNTIME': runtime, 'SIM_CALLS': str(calls_file),
               'DEVICE_LIST': json.dumps(inventory_by_runtime), 'PUMPSYNC_FULL_RESULTS_DIR': str(root / 'results' / name)}
        result = subprocess.run(['/bin/bash', str(preflight)], env=env, text=True, capture_output=True)
        assert result.returncode == 42, (name, result.stdout, result.stderr)
        calls = [json.loads(line) for line in calls_file.read_text().splitlines()]
        creations = [args for args in calls if args[:2] == ['simctl', 'create']]
        assert creations == ([['simctl', 'create', stock_name, model, runtime]] if create else []), (name, calls)
        assert calls[-1] == ['simctl', 'bootstatus', selected, '-b'], (name, calls)
        print(f'PASS: {name}')
    # Focused reruns accept only test filters and one supported text size, use
    # the same compact simulator, and restore the original text size.
    focused = scripts / 'run-focused-tests.sh'
    shutil.copyfile(source.with_name(focused.name), focused)
    (tools / 'xcrun').write_text('''#!/usr/bin/env python3
import json, os, sys
from pathlib import Path
args = sys.argv[1:]
if args == ['swiftc', '--version']:
    print('Apple Swift version 6.4.2 (fixture)')
    sys.exit(0)
with open(os.environ['SIM_CALLS'], 'a') as calls:
    print(json.dumps(args), file=calls)
if args == ['simctl', 'list', 'devices', 'available', '--json']:
    print(os.environ['DEVICE_LIST'])
elif args == ['simctl', 'ui', 'stock', 'content_size']:
    if os.environ.get('FAKE_RESTORE') == 'empty':
        sys.exit(0)
    if os.environ.get('FAKE_RESTORE') == 'stale' and Path(os.environ['SIM_CALLS']).read_text().count('content_size') > 1:
        print('large')
    else:
        print('medium')
elif args == ['simctl', 'ui', 'stock', 'content_size', 'medium'] and os.environ.get('FAKE_RESTORE') == 'error':
    sys.exit(1)
''')
    (tools / 'xcrun').chmod(0o755)
    calls_file = root / 'sim-calls.jsonl'
    env = {**base, 'SIM_CALLS': str(calls_file), 'PUMPSYNC_FOCUSED_RESULTS_DIR': str(root / 'focused'),
           'DEVICE_LIST': json.dumps({'devices': {runtime: [stock]}})}
    for name, arguments in [('no tests', []), ('unsupported text size', ['--text-size', 'huge', '-only-testing:A']),
                            ('unfiltered extra argument', ['-only-testing:A', '-jobs', '4'])]:
        calls_file.write_text('')
        result = subprocess.run(['/bin/bash', str(focused), *arguments], env=env, text=True, capture_output=True)
        assert result.returncode == 2 and calls_file.read_text() == '', (name, result)
        print(f'PASS: focused rerun rejects {name}')
    calls_file.write_text('')
    tests = ['-only-testing:PumpSyncTests/SyncTests/testA', '-only-testing:PumpSyncUITests/PumpSyncUITests/testAppLaunches']
    result = subprocess.run(['/bin/bash', str(focused), '--text-size', 'accessibility-extra-extra-extra-large', *tests],
                            env=env, text=True, capture_output=True)
    assert result.returncode == 0, (result.stdout, result.stderr)
    actual = json.loads((root / 'args.json').read_text())
    # The script makes the results folder absolute with `cd` and `pwd`, which keep the path as given. Resolving it
    # here would follow the macOS /var -> /private/var link in the temporary folder and never match.
    bundle = str(root / 'focused' / 'focused.xcresult')
    assert actual == ['test', '-project', 'PumpSync.xcodeproj', '-scheme', 'PumpSync', '-destination',
                      'platform=iOS Simulator,id=stock', '-jobs', '1', '-parallel-testing-enabled', 'NO',
                      *tests, '-resultBundlePath', bundle], actual
    sizes = [args[-1] for args in map(json.loads, calls_file.read_text().splitlines())
             if args[:2] == ['simctl', 'ui'] and len(args) == 5]
    assert sizes == ['accessibility-extra-extra-extra-large', 'medium'], sizes
    print('PASS: focused rerun uses the compact simulator and restores text size')
    native = '-only-testing:PumpSyncUITests/NativeRefactorUITests/testNativeTypographyAndFinalContentFollowSystemTextSize'
    for name, output, status in [
        ('missing typography evidence', 'Tests passed', 1),
        ('wrong observed category', 'NATIVE_TYPOGRAPHY category=UICTContentSizeCategoryL bodyLineHeight=1', 1),
        ('matching observed category',
         'NATIVE_TYPOGRAPHY category=UICTContentSizeCategoryAccessibilityXXXL bodyLineHeight=1', 0),
    ]:
        result = subprocess.run(
            ['/bin/bash', str(focused), '--text-size', 'accessibility-extra-extra-extra-large', native],
            env={**env, 'FAKE_OUTPUT': output, 'PUMPSYNC_FOCUSED_RESULTS_DIR': str(root / name)},
            text=True, capture_output=True,
        )
        assert result.returncode == status, (name, result.stdout, result.stderr)
        print(f'PASS: focused rerun typography check, {name}')
    for scenario in ('error', 'stale', 'empty'):
        calls_file.write_text('')
        result = subprocess.run(['/bin/bash', str(focused), *tests], env={
            **env, 'PUMPSYNC_FOCUSED_RESULTS_DIR': str(root / scenario), 'FAKE_RESTORE': scenario,
        }, text=True, capture_output=True)
        assert result.returncode == 1 and 'Focused rerun passed' not in result.stdout, (scenario, result)
        assert 'text size' in result.stderr, (scenario, result)
        if scenario == 'empty':
            assert not any(len(json.loads(line)) == 5 and 'content_size' in line
                           for line in calls_file.read_text().splitlines())
        print(f'PASS: focused rerun rejects unverified text size ({scenario})')
    result = subprocess.run(['/bin/bash', str(focused), *tests], env={
        **env, 'PUMPSYNC_FOCUSED_RESULTS_DIR': str(root / 'failed-test'),
        'FAKE_RESTORE': 'error', 'FAKE_STATUS': '65',
    }, text=True, capture_output=True)
    assert result.returncode == 65 and 'text size' in result.stderr, result
    print('PASS: restoration errors preserve the test failure status')
    matrix = scripts / 'validate-design-accessibility.sh'
    shutil.copyfile(source.with_name(matrix.name), matrix)
    sizes_xs = 'DESIGN_ACCESSIBILITY category=UICTContentSizeCategoryXS\nCORE_TYPOGRAPHY category=UICTContentSizeCategoryXS body=14'
    for index, output in enumerate([
        'Tests passed', 'DESIGN_ACCESSIBILITY category=UICTContentSizeCategoryL',
        sizes_xs, sizes_xs + '\nSIGNIN_TEST category=UICTContentSizeCategoryL note=fixture',
    ]):
        calls_file.write_text('')
        result = subprocess.run(['/bin/bash', str(matrix), 'stock'], env={
            **env, 'PUMPSYNC_DESIGN_RESULTS_DIR': str(root / f'matrix-{index}'), 'FAKE_OUTPUT': output
        }, text=True, capture_output=True)
        assert result.returncode == 1 and 'Expected UIKit category UICTContentSizeCategoryXS' in result.stderr, result
        sizes = [args[-1] for args in map(json.loads, calls_file.read_text().splitlines())
                 if args[:2] == ['simctl', 'ui'] and len(args) == 5]
        assert sizes == ['extra-small', 'medium'], sizes
    print('PASS: design checks reject missing or stale categories and restore the previous setting')
    for script, flags, folder in [(preflight, [], 'FULL'), (focused, tests, 'FOCUSED'), (matrix, ['stock'], 'DESIGN')]:
        previous = root / f'prior-{folder}'
        previous.mkdir()
        evidence = previous / 'environment.txt'
        evidence.write_text('previous run')
        for marker in (evidence, previous / 'focused.xcresult'):
            if marker != evidence:
                evidence.unlink()
                marker.mkdir()
            calls_file.write_text('')
            result = subprocess.run(['/bin/bash', str(script), *flags], env={
                **env, f'PUMPSYNC_{folder}_RESULTS_DIR': str(previous),
            }, text=True, capture_output=True)
            assert result.returncode != 0 and 'results' in result.stderr and not calls_file.read_text(), result
            if marker == evidence:
                assert evidence.read_text() == 'previous run'
            else:
                assert marker.is_dir() and not evidence.exists()
        print(f'PASS: {script.name} preserves earlier evidence before accessing the simulator')
print('Test runner regression checks passed.')
