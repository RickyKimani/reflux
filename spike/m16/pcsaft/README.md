# M16's probe: why FeOS's PC-SAFT is faster

Throwaway code, measured on 2026-12-29 on `m13` at `48e10f5`. The plan,
`docs/m16-plan.md`, has what it found.

| File | What it is |
|---|---|
| `probe_saft.v` | Counts and times each call a PT flash makes of PR, PC-SAFT and CPA. Goes in `tools/` of a copy of the tree. |
| `fast.v` | The prototype: PC-SAFT with what depends on T and n alone computed once, F in V on plain numbers, and the gradient by hand. No association, constant kij. Goes in `eos/` of a copy. |
| `probe_fast.v` | The prototype against today's code: the same numbers, and the time of each. Goes in `tools/`. |
| `after.v` | What came of it in steps 5 and 6: the time of a volume, of F, of a new T and composition, of the second derivatives and of a PT flash, PC-SAFT and CPA. `v -prod -cc gcc run spike/m16/pcsaft/after.v`. |
| `feos_time.py` | FeOS 0.11.0 on the same gas, taking turns with `probe_fast.exe`, whose path is its argument. |

Built with `v -prod -cc gcc -nocache`. The gas has no kij here, so its vapour
fractions differ from `testdata/m12_bench.json`'s in the tenth digit or so.

| µs, median of 15 | Turn 1 | Turn 2 |
|---|---|---|
| reflux as it is, PT flash | 17,848 | 14,678 |
| The prototype, PT flash | 1,925 | 1,413 |
| FeOS, PT flash | 1,537 | 1,513 |
| reflux as it is, one volume evaluation | 4.10 | 3.61 |
| The prototype, one volume evaluation | 0.30 | 0.23 |

The prototype's F and its derivatives agree with today's to 1.6e-13 at 24
states, and the three vapour fractions to 1e-14.
