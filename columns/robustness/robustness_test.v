// The column sweep's CI part (D20, exit criterion 7): the first ci_count of
// the seeded columns tools/column_sweep.vsh runs, each answer checked again
// from scratch; the cases that found bugs; and the committed report of the
// full sweep. Its unexplained failures, 48 of 1,200 after step 12's second
// start (74 before it; one of them, case 14, in the first ci_count), are
// held as a number that can't grow, as criterion 7 holds them (amended in
// step 12: the pairs are feasible by construction in their flows only).
import columns
import columns.robustness
import components
import math
import os

fn test_the_first_columns() {
	db := components.load_default()!
	cs, _ := robustness.cases(db, robustness.ci_count)!
	mut outcomes := []robustness.Outcome{}
	for c in cs {
		o := robustness.run(db, c)
		if o.class == .unexplained {
			eprintln('case ${c.index}: ${c.names} ${c.pair} ${c.config.specs}: ${o.detail}')
		}
		outcomes << o
	}
	t := robustness.tally(outcomes)
	println(t)
	assert t.unexplained <= 1
	assert t.solved + t.splits + t.refused + t.unexplained == robustness.ci_count
	// The families and pairs all appear in so many.
	for f in [robustness.Family.hydrocarbon, .polar, .absorber] {
		assert cs.any(it.family == f), '${f}'
	}
}

// found_bugs are cases of the full sweep that found the start's and the
// solvers' bugs (step 12's write-up in docs/m7-plan.md): 6, the start's
// boil-up without the feeds' vapour; 30, a 72-stage pinch, solved from 37
// stages, its traces' E rows held by the flow limit's log step; 53, a trace
// at 5.7e-42 mol/s, the step solved with the flows' columns scaled; 81's
// family, wide-boiling hydrocarbons, stays unexplained.
const found_bugs = [6, 30, 53]

fn test_the_cases_that_found_bugs() {
	db := components.load_default()!
	mut most := 0
	for i in found_bugs {
		most = math.max(most, i)
	}
	cs, _ := robustness.cases(db, most + 1)!
	for i in found_bugs {
		o := robustness.run(db, cs[i])
		assert o.class != .unexplained, 'case ${i}: ${o.detail}'
	}
}

// Case 808, three stages of a wide-boiling hydrocarbon mixture on
// (B, boil-up), fails from the products' start, its liquids linear between
// the products' and most of its stages near the lighter's bubble point, and
// has no shorter column; from the linear-T start it solves (D7 and D8 as
// amended in step 12, after the owner chose more solver work).
fn test_the_second_start() {
	db := components.load_default()!
	cs, _ := robustness.cases(db, 809)!
	c := cs[808]
	fl := robustness.fluid(db, c.family, c.names, c.liquid, c.henry)!
	col := columns.new_column(fl, c.config)!
	if _ := col.solve(second_start: false) {
		assert false, "case 808 solved from the products' start alone"
	}
	sol := col.solve()!
	assert sol.method.ends_with('from the linear-T start'), sol.method
	assert sol.fallback.starts_with("from the products' start: ")
	assert sol.checked.lnf <= columns.check_tol
}

// Case 133, four stages of isopropanol, water, methyl ethyl ketone and
// benzene, has a liquid that would split on its top stage: a failure the
// check proves, and so a split, not unexplained.
fn test_a_split_is_proved() {
	db := components.load_default()!
	cs, _ := robustness.cases(db, 134)!
	o := robustness.run(db, cs[133])
	assert o.class == .splits, '${o.class}: ${o.detail}'
}

fn test_the_committed_report() {
	// The full sweep takes too long for CI, so this reads what its last run
	// recorded.
	path := os.join_path(@VMODROOT, robustness.report_path)
	text := os.read_file(path) or { panic('${path}: ${err}. Run `v -prod -cc gcc run tools/column_sweep.vsh`.') }
	assert text.contains('from `columns/robustness`: ${robustness.full_count} seeded columns'), 'the report is not of the full sweep'
	marker := '| **Unexplained** | **'
	at := text.index(marker) or { panic('no unexplained row') }
	n := text[at + marker.len..].all_before('**').int()
	assert n <= 48, 'the full sweep has ${n} unexplained failures, more than 48'
}

// The cases are seeded: the same every time, each within its family's
// ranges, its feed's flows summing to 100 mol/s, and (D, R) and
// (B, boil-up) feasible by constant molar overflow.
fn test_the_cases_are_seeded() {
	db := components.load_default()!
	a, ra := robustness.cases(db, 30)!
	b, rb := robustness.cases(db, 30)!
	assert ra == rb
	// Some draws are raised to the feasibility rule: its bound met exactly.
	many, _ := robustness.cases(db, 200)!
	mut raised := [0, 0]
	for c in many {
		total := 100.0
		beta := c.feed_beta[0]
		if c.pair == .d_r {
			d, r := c.values[0], c.values[1]
			if math.abs((r + 1.0) * d * 0.6 - beta * total) <= 1e-9 * total {
				raised[0]++
			}
		} else if c.pair == .b_boilup {
			bb, s := c.values[0], c.values[1]
			if math.abs(0.6 * (s * bb + beta * total) - (total - bb)) <= 1e-9 * total {
				raised[1]++
			}
		}
	}
	assert raised[0] > 0 && raised[1] > 0, '${raised}'
	for k in 0 .. 30 {
		assert a[k].names == b[k].names && a[k].config.specs == b[k].config.specs
		assert a[k].config.feeds.map(it.flows) == b[k].config.feeds.map(it.flows)
		c := a[k]
		n := c.config.stages
		if c.family == .absorber {
			assert n >= 3 && n <= 30 && c.pair == .none && c.config.specs.len == 0
			continue
		}
		assert n >= 3 && n <= 80
		f := c.config.feeds[0]
		assert f.stage >= 2 && f.stage <= n - 1
		mut total := 0.0
		for x in f.flows {
			total += x
		}
		assert math.abs(total - 100.0) <= 1e-12
		beta := c.feed_beta[0]
		match c.pair {
			.d_r {
				d, r := c.values[0], c.values[1]
				assert (r + 1.0) * d * 0.6 >= beta * total * (1.0 - 1e-12)
			}
			.b_boilup {
				bb, s := c.values[0], c.values[1]
				assert 0.6 * (s * bb + beta * total) >= (total - bb) * (1.0 - 1e-12)
			}
			else {}
		}
	}
}
