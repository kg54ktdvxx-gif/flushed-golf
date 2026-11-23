# Audit tools: is the drawn club path on the club head? (22 Nov 2026)

Made for `Docs/AUDIT_2026-11-22.md`. They judge the finished path on real frames, which nothing in
the project did before (the stage 9 comparisons count heads kept, not where they are).
Python: `MLTraining/.quantize_venv/bin/python`. Pictures and results stay outside git
(`TestResults/audit-2026-11-22/`).

| Tool | What it does |
|---|---|
| `sample_path.py` | For each analysed swing, 15 moments (4 back, top, 5 down, impact, 4 after): the frame cut around the path's point, ring = path, cross = the detector's own point. Sheets of two swings, three rows each, and `index.json` |
| `judged17.json` | The by-eye verdicts on the 270 tiles of the 17 Nov swings: everything not listed is on the head |
| `zoom.py` | Chosen tiles again, closer or wider (`TILE`, `CROP`, `COLS` in the environment) |
| `probe_candidates.py` | Every club the model proposes on a frame, as text |
| `probe_sheet.py` | The same, drawn on chosen tiles beside the path's point |
| `eval_sample.py` | How often the model's most confident proposal is on the head, by model and picture size, against the verdicts |
| `screen.py` | Lists and draws the moments where the path and the model shown a 960 px picture disagree, to judge by eye (`CORE=1` leaves out after-impact moments where only the path has a point) |
| `ab_saved.sh` | The 18 cut-out swings of 17 Nov through the pipeline with the shipped model and another |
| `compare_paths.py` | The path before and after a change at the same sampled moments: how far each point moved, and how far each is from the head where the verdicts give its place |
| `changed_choice.py` | The frames where another of the detector's proposals than its most confident became the club (saved by `PipelineDiagnostics --dump-trail-inputs`), drawn with both, to judge by eye; `runs` shows every run of such frames once |
| `diag_crop.py` | Would showing the detector only the part of the picture round the golfer find more heads? The shipped model on the whole picture and on a cut round the golfer, against the verdicts |

## Things that went wrong, so they are not repeated

- **Frames must come from the clip the result was made from.** `TestResults/live-replay/analysis`
  holds results for the cut clips in `TestResults/live-replay/saved`, whose frame numbers differ from
  the uncut videos in `TestVideos/CaptureProbe/2026-11-17/range` on six of the 18 (they start 0.5 to
  2 s in). Drawn on the uncut frames, the path looks wrong when it is not.
- **The 960 px check is not the truth.** With the shipped weights it puts the head short, on the
  shaft, at some backswing and downswing moments (about 20 of 765 on 20 Nov), and on net-post tops.
  A disagreement is a moment to look at, not a path error.
- **After impact a small tile misleads.** Draw the model's proposal with its line to the grip
  (`probe_sheet.py`) before calling the path off: twice the "missing" club was there.

## The runs of 22 Nov

```
# 17 Nov, 18 swings, 270 tiles, all judged by eye
python sample_path.py TestResults/live-replay/analysis TestResults/live-replay/saved <dump_list> <out>/path17
python eval_sample.py <out>/path17 TestResults/live-replay/analysis judged17.json "v11@640=<v11 weights.pt>@640" "v11@960=<v11 weights.pt>@960"
# 20 Nov, 51 swings, 765 tiles, screened
python sample_path.py TestResults/range-2026-11-20/analysis TestResults/range-2026-11-20/swings <dump_list> <out>/path20
CORE=1 python screen.py <out>/path20 TestResults/range-2026-11-20/analysis <v11 weights.pt> <out>/path20/screen.jpg
```

`<dump_list>` is `swiftc -O -o dump_list MLTraining/Scripts/stage9/dump_list.swift`.
