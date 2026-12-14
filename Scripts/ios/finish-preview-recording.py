"""Validate one fresh simulator take before replacing any earlier raw files."""

import json
import math
import os
from pathlib import Path
import subprocess
import sys


def validate_movie(movie):
    probe = subprocess.check_output([
        "ffprobe", "-v", "error", "-select_streams", "v:0",
        "-show_entries", "stream=width,height:format=duration", "-of", "json", str(movie)
    ])
    metadata = json.loads(probe)
    streams = metadata["streams"]
    duration = float(metadata["format"]["duration"])
    if not streams or not math.isfinite(duration) or duration <= 0:
        raise ValueError("Missing or empty video stream")
    width, height = streams[0]["width"], streams[0]["height"]
    if min(width, height) <= 0:
        raise ValueError("Invalid recording dimensions")
    return width, height, duration


def replace_take(files):
    # Staging and output share a filesystem. Preserve the previous set if a
    # move fails partway through, including the iPad portrait alias.
    previous, moved = [], []
    try:
        for item in files:
            target = item.parent.parent / item.name
            if target.exists() or target.is_symlink():
                if not (target.is_file() or target.is_symlink()):
                    raise ValueError(f"Unexpected output type for {target.name}")
                backup = item.with_name("previous-" + item.name)
                os.replace(target, backup)
                previous.append((backup, target))
            os.replace(item, target)
            moved.append((target, item))
    except BaseException:
        for target, item in reversed(moved):
            os.replace(target, item)
        for backup, target in reversed(previous):
            os.replace(backup, target)
        raise
    for backup, _ in previous:
        backup.unlink()


def finish(directory, display, device, orientation, rotated, started):
    if not display or Path(display).name != display:
        raise ValueError("Invalid display name")
    stage = Path(directory)
    if not stage.name.startswith(f".take-{display}-") or stage.is_symlink():
        raise ValueError("Expected a private staging folder for this display")
    movie = stage / f"{display}.mov"
    log = stage / f"{display}.events.json"
    width, height, duration = validate_movie(movie)
    data = json.loads(log.read_text())
    events = data["events"]
    if data["orientation"] != orientation or not events or events[-1]["name"] != "end":
        raise ValueError("Missing final event or unexpected recording orientation")
    previous = 0
    for event in events:
        event["t"] = round(event["t"] - float(started), 3)
        if not math.isfinite(event["t"]) or event["t"] < previous:
            raise ValueError("Preview event time is invalid")
        previous = event["t"]
    # The compositor pads the last still frame by up to four seconds.
    if previous > duration + 4:
        raise ValueError("The recording ends too early for its event log")
    data.update(display=display, device=device, rotatedScreen=rotated == "1")
    log.write_text(json.dumps(data, indent=2, sort_keys=True))
    files = [movie, log]
    if display == "ipad-multitask":
        alias = stage / f"{display}-portrait.mov"
        alias.symlink_to(movie.name)
        window = sorted(data["window"])
        data.update(display=display + "-portrait", orientation="portrait", window=window)
        portrait = stage / f"{display}-portrait.events.json"
        portrait.write_text(json.dumps(data, indent=2, sort_keys=True))
        files += [alias, portrait]
    replace_take(files)
    stage.rmdir()
    print(f"Recorded {display}: {stage.parent / movie.name} ({width}x{height})")


if __name__ == "__main__":
    finish(*sys.argv[1:])
