"""Builds report.md for one run of tv_device_test.sh.

Usage: python3 -I tv_test_report.py <run folder> [xcodebuild exit status]

Reads, from the run folder:
- raw/manifest.json and the test's attachments (phone screenshots and steps.json), exported
  from result.xcresult by xcresulttool;
- tv/index.tsv: one line per Apple TV screenshot (start, end, file), on the Mac's clock;
- tv_trace.log: the app's TV events (TVTrace in TVDisplay.swift), on the phone's clock.
Both clocks are set by the network, so they agree to well under a second.

Writes report.md with the checks, the timings and a phone and a TV picture for each step.
Only the standard library and macOS's sips are used.
"""

import json
import statistics
import subprocess
import sys
from pathlib import Path

# A step's TV picture is the first screenshot started this long after the step, so AirPlay has
# had time to show it
TV_LAG = 1.0
# Provisional: the replay should be playing on the TV this soon after the swing is saved
REPLAY_LIMIT = 3.0


def load_steps(run):
    manifest_path = run / "raw" / "manifest.json"
    if not manifest_path.exists():
        return [], {}
    manifest = json.loads(manifest_path.read_text())
    attachments = [a for test in manifest for a in test.get("attachments", [])]
    steps, shots = [], {}
    for attachment in attachments:
        name = attachment.get("suggestedHumanReadableName", "")
        file = run / "raw" / attachment["exportedFileName"]
        if name.startswith("steps") and file.suffix == ".json":
            steps = json.loads(file.read_text())
        elif file.suffix.lower() in (".png", ".jpeg", ".jpg"):
            # "01_launched_0_<id>.png" → "01_launched"
            label = name.rsplit("_", 2)[0] if name.count("_") >= 2 else Path(name).stem
            shots[label] = file
    return steps, shots


def load_tv(run):
    rows = []
    index = run / "tv" / "index.tsv"
    if index.exists():
        for line in index.read_text().splitlines():
            start, stop, file = line.split("\t")
            if file != "failed":
                rows.append((float(start), float(stop), file))
    return rows


def load_trace(run):
    events = []
    trace = run / "tv_trace.log"
    if trace.exists():
        for line in trace.read_text().splitlines():
            parts = line.split("\t")
            if len(parts) >= 2:
                events.append((float(parts[0]), parts[1], parts[2] if len(parts) > 2 else ""))
    return sorted(events)


def phone_picture(run, file, label):
    folder = run / "phone"
    folder.mkdir(exist_ok=True)
    out = folder / f"{label}.jpg"
    subprocess.run(
        ["sips", "-s", "format", "jpeg", "-s", "formatOptions", "75", "-Z", "900", str(file), "--out", str(out)],
        capture_output=True,
    )
    return out.relative_to(run) if out.exists() else None


def first(events, name, after, contains=None):
    for time, event, detail in events:
        if event == name and time >= after and (contains is None or contains in detail):
            return time, detail
    return None


def main():
    run = Path(sys.argv[1])
    status = sys.argv[2] if len(sys.argv) > 2 else "?"
    steps, shots = load_steps(run)
    tv = load_tv(run)
    events = load_trace(run)
    step_rows = [s for s in steps if "step" in s]
    checks = [(s["check"], s["passed"]) for s in steps if "check" in s]
    step_time = {s["step"].split("_", 1)[1]: s["time"] for s in step_rows}
    origin = step_rows[0]["time"] if step_rows else (events[0][0] if events else 0)

    def at(t):
        return f"{t - origin:+.1f} s"

    # MARK: Timings from the trace

    connected = [e for e in events if e[1] == "tv.connected"]
    film = step_time.get("film_open")
    closed = step_time.get("camera_closed")
    ended = step_time.get("session_ended")
    if film:
        checks.append(("The TV got the app's own screen while Film was open (tv.connected)",
                       any(film - 15 <= t <= (closed or film + 600) for t, _, _ in connected)))
        checks.append(("The TV's LIVE pane got the camera (tv.live on)",
                       first(events, "tv.live", film - 15, "on") is not None))
    if ended and closed:
        gone = [t for t, e, _ in events if e in ("tv.disconnected", "tv.released") and t >= ended - 1]
        checks.append(("The TV went back to a copy of the phone when the camera closed (tv.disconnected)",
                       any(t <= closed + 1 for t in gone)))

    swings = []
    for time, event, detail in events:
        if event != "swing.saved":
            continue
        swing_id = detail
        fake = first(events, "fake.swing", time - 2, swing_id)
        stop = [t for t, e, _ in events if e == "recording.stop" and time - 30 <= t <= time]
        shown = first(events, "tv.swing", time - 0.5, swing_id)
        start = first(events, "replay.start", time - 0.5, swing_id)
        ready = first(events, "replay.ready", time - 0.5, swing_id)
        if start and "ready=true" in start[1]:
            ready = start
        playing = first(events, "replay.playing", time - 0.5, swing_id)
        swings.append({
            "id": swing_id, "saved": time, "fake": fake is not None,
            "recording_stop": stop[-1] if stop else None,
            "shown": shown[0] if shown else None, "start": start[0] if start else None,
            "ready": ready[0] if ready else None, "playing": playing[0] if playing else None,
        })
    for number, swing in enumerate(swings, 1):
        kind = "fake" if swing["fake"] else "real"
        delay = swing["playing"] - swing["saved"] if swing["playing"] else None
        checks.append((f"Swing {number} ({kind}): replay playing on the TV within {REPLAY_LIMIT:.0f} s of being saved"
                       + (f" ({delay:.2f} s)" if delay is not None else " (never)"),
                       delay is not None and delay <= REPLAY_LIMIT))

    frames = []
    for time, event, detail in events:
        if event == "tv.frames":
            values = dict(part.split("=") for part in detail.split())
            frames.append((time, float(values["fps"]), int(values["hitches"]), float(values["longest"].rstrip("ms"))))
    max_fps = None
    if connected:
        for part in connected[0][2].split():
            if part.startswith("maxfps="):
                max_fps = float(part.split("=")[1])
    if frames and max_fps:
        median = statistics.median(f[1] for f in frames)
        checks.append((f"The app drew the TV at its full rate (median {median:.1f} of {max_fps:.0f} fps)",
                       median >= 0.9 * max_fps))

    # MARK: Report

    lines = [f"# Replays on a TV: on-device run {run.name}", ""]
    lines += [f"xcodebuild exit status: {status} (0 is a pass). "
              f"{len(step_rows)} steps, {len(tv)} Apple TV screenshots, {len(events)} trace events.", ""]

    lines += ["## Checks", "", "| | Check |", "|---|---|"]
    for what, passed in checks:
        lines.append(f"| {'✅' if passed else '❌'} | {what} |")
    lines.append("")

    lines += ["## From swing saved to the replay on the TV", "",
              "Times on the phone, from the moment the swing was saved (`swing.saved`). "
              "AirPlay's own delay comes on top and can't be measured from the phone.", "",
              "| Swing | Kind | Recording stopped | TV given the swing | Player started | Ready | Playing |",
              "|---|---|---|---|---|---|---|"]

    def rel(value, base):
        return f"{value - base:+.2f} s" if value is not None else "—"

    for number, swing in enumerate(swings, 1):
        lines.append(f"| {number} | {'fake' if swing['fake'] else 'real'} | {rel(swing['recording_stop'], swing['saved'])} "
                     f"| {rel(swing['shown'], swing['saved'])} | {rel(swing['start'], swing['saved'])} "
                     f"| {rel(swing['ready'], swing['saved'])} | {rel(swing['playing'], swing['saved'])} |")
    if not swings:
        lines.append("| — | no swing reached the session | | | | | |")
    lines.append("")

    if frames:
        lines += ["## How evenly the app drew on the TV", "",
                  f"Every 5 s while the TV's screen was connected (its most: {max_fps or '?'} fps). "
                  "A hitch is a frame more than 1.5 frame times after the last.", "",
                  "| At | fps | Hitches | Longest gap |", "|---|---|---|---|"]
        for time, fps, hitches, longest in frames:
            lines.append(f"| {at(time)} | {fps:.1f} | {hitches} | {longest:.0f} ms |")
        lines.append("")

    lines += ["## Steps", "",
              f"The TV picture is the first Apple TV screenshot started at least {TV_LAG:.0f} s after the step. "
              "Each screenshot takes about 2 s.", "",
              "| Step | Note | iPhone | Apple TV |", "|---|---|---|---|"]
    for row in step_rows:
        label, time = row["step"], row["time"]
        phone = phone_picture(run, shots[label], label) if label in shots else None
        tv_shot = next(((start, file) for start, _, file in tv if start >= time + TV_LAG), None)
        phone_cell = f'<img src="{phone}" width="220">' if phone else "—"
        tv_cell = (f'<img src="{tv_shot[1]}" width="420"><br>{tv_shot[0] - time:+.1f} s' if tv_shot else "—")
        lines.append(f"| {label} ({at(time)}) | {row.get('note', '')} | {phone_cell} | {tv_cell} |")
    lines.append("")

    lines += ["## Trace", "", "```"]
    for time, event, detail in events:
        lines.append(f"{at(time):>9}  {event:<18} {detail}")
    lines += ["```", ""]

    (run / "report.md").write_text("\n".join(lines))
    failed = [what for what, passed in checks if not passed]
    print(f"{len(checks) - len(failed)} of {len(checks)} checks passed.")
    for what in failed:
        print(f"  failed: {what}")


if __name__ == "__main__":
    main()
