# M16's spikes

Throwaway code from step 0 (2026-12-29). What each one found is in
`docs/m16-plan.md`, "Step 0, written up". Every `.txt` is its script's output.

| Folder | The question | Run by |
|---|---|---|
| `pcsaft/` | Why is FeOS's PC-SAFT faster? | its own README |
| `cuts/` | Which correlations suit a petroleum cut? Tried on reflux's own hydrocarbons, and against DWSIM's copies | `uv run spike/m16/cuts/correlations.py` |
| `extractor/` | Does a Newton solve Seader's example 10.5, and from what start? | `uv run spike/m16/extractor/extractor.py` (73 s) |
| `extractor/chemsep.py` | Does ChemSep's solver run an extractor from a script? No | `uv run spike/m16/extractor/chemsep.py` |
| `loops/` | Can M13's derivatives close a loop that has no feed? | `closed.py`, with a built Python package on `PYTHONPATH` |
| `installer/` | Can NSIS draw a window of our own? | `logo.py`, `makensis window.nsi`, then `shoot.ps1` for the pictures |

- `loops/chiller.toml` and `loops/fridge_closed.toml` are closed loops, and
  `loops/feed_effluent.toml` is a feed warmed by its own product. 0.13.0 refuses
  all three. It should have solved the last, and does since step 2.
- `installer/window.nsi` installs nothing. It was built with the NSIS 3.13 that
  Tauri downloads. `/light=1` and `/dark=1` choose its theme.
