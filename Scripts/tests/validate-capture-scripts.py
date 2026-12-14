#!/usr/bin/env python3
"""Exercise capture failure paths with a disposable filesystem and simulated Xcode tools."""

import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

SCRIPTS = Path(__file__).resolve().parents[1] / "ios"
PREVIEW = "record-app-previews.sh"
LOOKUP = "simctl list --json"
MEDUSA = "SBMedusaMultitaskingEnabled"
CHAMOIS = "SBChamoisWindowingEnabled"

SIMULATOR = r'''#!/usr/bin/env python3
import json, os, plistlib, sys
from pathlib import Path

root = Path(os.environ["SANDBOX"])
args = sys.argv[1:]
with (root / "calls").open("a") as calls:
    print(" ".join(args), file=calls)
if args[:2] == ["simctl", "list"]:
    sys.exit(51)
assert args[0] == "simctl" and args[2] == "fixture", args
state = root / "settings"
prefs = json.loads(state.read_text())
if args[1] == "ui":
    assert args[3] == "appearance"
    if len(args) == 4:
        print(prefs["appearance"])
    else:
        prefs["appearance"] = args[4]
elif args[1] == "status_bar":
    if args[3] == "list":
        print("Current Status Bar Overrides:\n=============================")
        if prefs["custom"]:
            print("Time: 3:14")
    else:
        prefs["custom"] = args[3] != "clear"
elif args[1] == "spawn":
    assert args[3] == "defaults"
    if args[4] == "export":
        sys.stdout.buffer.write(plistlib.dumps(prefs))
    elif args[4] == "delete":
        del prefs[args[6]]
    else:
        assert args[4] == "write"
        prefs[args[6]] = args[-1] == "true"
elif args[1] == "io":
    assert args[3:-1] == ["screenshot", "--display=primary", "--mask=ignored"]
    Path(args[-1]).write_bytes(b"example frame")
elif args[1] not in ["bootstatus", "shutdown"]:
    raise SystemExit(f"Unexpected simulator operation {args[1]}")
state.write_text(json.dumps(prefs))
'''


# Run as a child of the real loopback server. The fixture does not open Xcode.
FRAME_CHECK = r'''#!/usr/bin/env python3
import hashlib, http.client, os
from urllib.parse import urlsplit

endpoint = urlsplit(os.environ["TEST_RUNNER_PUMPSYNC_LISTING_SCREENSHOT_URL"])
assert endpoint.scheme == "http" and endpoint.hostname == "127.0.0.1" and endpoint.port
assert endpoint.path.startswith("/screenshot/") and len(endpoint.path.split("/")[-1]) >= 32
for path in ["/screenshot", "/screenshot/invalid", endpoint.path]:
    connection = http.client.HTTPConnection(endpoint.hostname, endpoint.port, timeout=4)
    connection.request("GET", path)
    response = connection.getresponse()
    if path == endpoint.path:
        assert response.status == 200 and response.getheader("Cache-Control") == "no-store"
        assert response.getheader("Content-Type") == "image/png" and response.read() == b"example frame"
    else:
        assert response.status == 404
    connection.close()
print(hashlib.sha256(endpoint.path.encode()).hexdigest())
'''


def executable(name, contents):
    path = tools / name
    path.write_text(contents)
    path.chmod(0o755)


def run(script, *args, custom=False, **options):
    original = {"appearance": "dark", "custom": custom, MEDUSA: True}
    settings.write_text(json.dumps(original))
    calls.write_text("")
    result = subprocess.run(
        ["/bin/bash", str(ios / script), *args], cwd=root, capture_output=True,
        timeout=30, text=True, env={**env, **options})
    assert result.returncode != 0, result
    assert original == json.loads(settings.read_text()), (result.stderr, settings.read_text())
    assert marker.read_text() == "retain"
    return result, calls.read_text()


def finish(*, success):
    result = subprocess.run(
        ["python3", str(ios / "finish-preview-recording.py"), str(take), "ipad-multitask",
         "iPad", "landscape", "0", "100"], env=env, capture_output=True, text=True, timeout=10)
    assert (result.returncode == 0) == success, result


with tempfile.TemporaryDirectory(prefix="pumpsync capture ") as name:
    root = Path(name)
    ios = root / "Scripts/ios"
    shutil.copytree(SCRIPTS, ios)
    tools = root / "bin"
    tools.mkdir()
    output, work = root / "output", root / "work"
    output.mkdir()
    work.mkdir()
    marker, settings, calls = work / "unrelated", root / "settings", root / "calls"
    marker.write_text("retain")
    env = dict(PATH=f"{tools}:{os.environ['PATH']}", HOME=name, TMPDIR=name, SANDBOX=name,
               WORK_DIR=str(work), OUTPUT_DIR=str(output), SIMULATOR_UDID="fixture", DUO_DISPLAY="outer")
    executable("xcrun", SIMULATOR)
    executable("xcodebuild", "#!/bin/bash\nexit 42\n")
    executable("date", "#!/bin/bash\necho 123\n")
    executable("open", "#!/bin/bash\nexit 77\n")
    executable("ffprobe", '''#!/bin/bash
echo '{"streams":[{"width":200,"height":100}],"format":{"duration":"12.4"}}'
''')

    for device in ("iphone", "ipad", "iphone-duo"):
        capture = f"capture-{device}-app-store-screenshots.sh"
        if device != "iphone-duo":
            for option in ("RESULT_BUNDLE", "ATTACHMENTS_DIR"):
                failure, trace = run(capture, **{option: str(work)})
                assert option in failure.stderr and not trace, failure
        for custom in (True, False):
            failure, trace = run(capture, custom=custom)
            assert failure.returncode == 42, (device, failure)
            assert ("status_bar fixture override" in trace) != custom, trace
            if device == "ipad":
                assert MEDUSA + " -bool false" in trace and CHAMOIS + " -bool false" in trace
    print("PASS: listing scripts preserve unrelated files, status, appearance and iPad windowing")

    executable("check-frame", FRAME_CHECK)
    digests = set()
    for _ in range(2):
        calls.write_text("")
        check = subprocess.run(
            ["python3", str(ios / "capture-listing-framebuffer.py"), "fixture", "primary", "check-frame"],
            env=env, text=True, capture_output=True, timeout=15)
        assert check.returncode == 0, check
        assert "/screenshot/" not in check.stdout + check.stderr
        assert calls.read_text().count("io fixture screenshot") == 1
        digests.add(check.stdout.strip())
    assert len(digests) == 2
    print("PASS: native display requests need a new private URL for each run")

    failure, trace = run(PREVIEW, "ipad")
    assert failure.returncode == 42 and MEDUSA in trace
    failure, trace = run(PREVIEW, "ipad-multitask")
    assert trace.startswith(LOOKUP) and len(trace.splitlines()) == 1, trace
    print("PASS: a failed preview lookup cannot fall back to a shared iPad")

    display = "ipad-multitask"
    take = output / ".take-ipad-multitask-example"
    take.mkdir()
    movie, log = output / (display + ".mov"), output / (display + ".events.json")
    movie.write_text("earlier movie")
    log.write_text("earlier log")
    (take / movie.name).write_text("new movie")
    payload = dict(window=[100, 50], orientation="landscape", events=[
        dict(name="sidebar", t=101), dict(name="rotate", t=107), dict(name="end", t=110)])
    for bad in ([], payload["events"][:-1], [dict(name="end", t=80)], [dict(name="end", t=125)]):
        (take / log.name).write_text(json.dumps({**payload, "events": bad}))
        finish(success=False)
        assert movie.read_text() == "earlier movie" and log.read_text() == "earlier log"
    (take / log.name).write_text(json.dumps(payload))
    alias = output / (display + "-portrait.mov")
    alias.mkdir()
    finish(success=False)
    assert movie.read_text() == "earlier movie" and log.read_text() == "earlier log"
    alias.rmdir()
    (take / log.name).write_text(json.dumps(payload))
    if (take / alias.name).is_symlink():
        (take / alias.name).unlink()
    finish(success=True)
    assert movie.read_text() == "new movie" and alias.is_symlink() and alias.samefile(movie)
    assert json.loads(log.read_text())["events"][-1]["t"] == 10
    portrait = json.loads((output / (display + "-portrait.events.json")).read_text())
    assert portrait["orientation"] == "portrait" and portrait["window"] == [50, 100]
    print("PASS: invalid or interrupted takes preserve the old files and valid recordings include portrait metadata")
