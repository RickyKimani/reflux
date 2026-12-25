#!/usr/bin/env -S v

// column_sweep.vsh runs M7's column sweep (D20, criterion 7) and writes
// docs/column-robustness.md:
//
//     v -prod -cc gcc run tools/column_sweep.vsh         # all the cases
//     v -prod -cc gcc run tools/column_sweep.vsh 100     # just the first 100
//
// columns/robustness/robustness_test.v runs the first few in CI. ChemSep's
// outcomes on the same cases, testdata/m7_sweep_chemsep.json, come from
// tools/gen_m7_chemsep.py, which reads the cases this writes with --cases.
import columns.robustness
import components
import time

chdir(dir(dir(@FILE)))!
args := arguments()
count := if args.len > 1 && args[1] != '--cases' { args[1].int() } else { robustness.full_count }
db := components.load_default()!
cs, rejected := robustness.cases(db, count)!
if '--cases' in args {
	path := args[args.index('--cases') + 1]
	write_file(path, robustness.cases_json(cs))!
	println('wrote ${cs.len} cases to ${path}')
	exit(0)
}
mut outcomes := []robustness.Outcome{}
sw := time.new_stopwatch()
for c in cs {
	o := robustness.run(db, c)
	if o.class == .unexplained {
		println('case ${c.index} ${c.family} ${c.pair} ${c.config.stages} stages: ${o.detail}')
	}
	outcomes << o
	if (c.index + 1) % 100 == 0 {
		println('${c.index + 1} cases, ${sw.elapsed().seconds():.1f} s')
	}
}
write_file(robustness.report_path, robustness.report(outcomes, rejected, robustness.chemsep_outcomes()!))!
println('wrote ${robustness.report_path}: ${robustness.tally(outcomes)}')
