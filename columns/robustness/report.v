module robustness

import json2
import math
import os
import strings

pub const report_path = 'docs/column-robustness.md'

// chemsep_path is ChemSep's outcomes on the same cases, from
// tools/gen_m7_chemsep.py's `sweep` part.
pub const chemsep_path = 'testdata/m7_sweep_chemsep.json'

// ChemSepOutcome is what ChemSep LITE made of a case: not modelled (and
// why), or run, converged or not, in how many iterations.
pub struct ChemSepOutcome {
pub:
	index      int
	modelled   bool
	converged  bool
	iterations int
	why        string
}

// chemsep_outcomes reads ChemSep's outcomes, if the file is there.
pub fn chemsep_outcomes() !map[int]ChemSepOutcome {
	path := os.join_path(@VMODROOT, chemsep_path)
	if !os.exists(path) {
		return map[int]ChemSepOutcome{}
	}
	raw := (json2.decode[json2.Any](os.read_file(path)!)!).as_map()
	mut out := map[int]ChemSepOutcome{}
	for a in (raw['cases'] or { return error('${chemsep_path} has no cases') }).as_array() {
		c := a.as_map()
		index := (c['index'] or { return error('a case with no index') }).int()
		out[index] = ChemSepOutcome{
			index:      index
			modelled:   (c['modelled'] or { json2.Any(false) }).bool()
			converged:  (c['converged'] or { json2.Any(false) }).bool()
			iterations: (c['iterations'] or { json2.Any(0) }).int()
			why:        (c['why'] or { json2.Any('') }).str()
		}
	}
	return out
}

// cases_json is the cases as tools/gen_m7_chemsep.py reads them: each
// column's compounds, model, stages, condenser, feeds, pressure and its
// pair's two numbers.
pub fn cases_json(cs []Case) string {
	mut arr := []json2.Any{}
	for c in cs {
		mut feeds := []json2.Any{}
		for k, f in c.config.feeds {
			feeds << json2.Any({
				'name':  json2.Any(f.name)
				'stage': json2.Any(f.stage)
				'flows': json2.Any(f.flows.map(json2.Any(it)))
				'T':     json2.Any(c.feed_t[k])
				'beta':  json2.Any(c.feed_beta[k])
				'P':     json2.Any(f.p)
			})
		}
		arr << json2.Any({
			'index':     json2.Any(c.index)
			'family':    json2.Any(c.family.str())
			'names':     json2.Any(c.names.map(json2.Any(it)))
			'liquid':    json2.Any(c.liquid)
			'henry':     json2.Any(c.henry.map(json2.Any(it)))
			'pair':      json2.Any(c.pair.str())
			'values':    json2.Any(c.values.map(json2.Any(it)))
			'keys':      json2.Any(c.keys.map(json2.Any(it)))
			'stages':    json2.Any(c.config.stages)
			'condenser': json2.Any(c.config.condenser.str())
			'reboiler':  json2.Any(c.config.reboiler.str())
			'P':         json2.Any(c.config.pressure.top)
			'feeds':     json2.Any(feeds)
			'specs':     json2.Any(c.config.specs.map(json2.Any(it)))
		})
	}
	return json2.encode(json2.Any({
		'seed':  json2.Any(u64(seed).str())
		'cases': json2.Any(arr)
	}), prettify: true) + '\n'
}

fn median(xs []int) int {
	if xs.len == 0 {
		return 0
	}
	mut s := xs.clone()
	s.sort()
	return s[s.len / 2]
}

// reason_kind is a rejected draw's reason, its first clause.
fn reason_kind(why string) string {
	return why.all_before(':')
}

// report is docs/column-robustness.md: the set, the outcomes by family and
// pair, how the answers were reached, every case not solved with its
// reason, and ChemSep's outcomes beside reflux's where it ran.
pub fn report(outcomes []Outcome, rejected []string, chemsep map[int]ChemSepOutcome) string {
	mut b := strings.new_builder(1 << 16)
	t := tally(outcomes)
	b.writeln('# Column robustness')
	b.writeln('')
	b.writeln("M7's column sweep (D20, exit criterion 7), written by `tools/column_sweep.vsh`")
	b.writeln('from `columns/robustness`: ${outcomes.len} seeded columns (seed ${seed}), each')
	b.writeln("solved by D7's strategy and its answer checked again from scratch by D9's")
	b.writeln('check, each failure classified. Regenerate it after a change to the column')
	b.writeln('solvers, the start or the check:')
	b.writeln('')
	b.writeln('```')
	b.writeln('v -prod -cc gcc run tools/column_sweep.vsh')
	b.writeln('```')
	b.writeln('')
	b.writeln('## The set')
	b.writeln('')
	b.writeln('- **Hydrocarbons on PR:** 2 to 6 of ${hydrocarbons.len}, 1 to 30 bar.')
	b.writeln("- **Polar mixtures on γ–φ:** 2 to 4 of ${polar.len}, 0.3 to 5 bar, NRTL where ChemSep's bank")
	b.writeln("  has every pair and UNIFAC where it doesn't; an ideal gas.")
	b.writeln('- **Absorbers:** water, half of them with acetone, methanol or ethanol, taking')
	b.writeln("  up 1 to 3 of ${gases.len} gases by Henry's law, 1 to 20 bar, 3 to 30 stages, the")
	b.writeln('  gas into the bottom stage and the water onto the top, L/G 0.5 to 5.')
	b.writeln('- **The columns:** 3 to 80 stages, a partial reboiler, a total condenser or')
	b.writeln('  (one in five) a partial one, 100 mol/s of feed on any stage between them,')
	b.writeln('  at its bubble point or (half of them) a vapour fraction drawn in (0, 1), at')
	b.writeln("  the column's pressure.")
	b.writeln('- **The pairs:**')
	b.writeln('  - (D, R) and (B, boil-up), feasible by construction in their flows: D or B is 5% to 95% of')
	b.writeln('    the feed and the ratio 0.2 to 20, raised where, by constant molar')
	b.writeln("    overflow, less than 40% of the top's vapour would come from the reboiler")
	b.writeln('    or less than 40% of it go back as reflux;')
	b.writeln("  - (R, purity): the light key's mole fraction at the top, 0.3 to 0.95 of a")
	b.writeln("    perfect split's;")
	b.writeln("  - (recovery, recovery): the light key's at the top, the heavy key's at the")
	b.writeln('    bottom, each 0.7 to 0.98.')
	b.writeln('')
	b.writeln("  The keys are adjacent by K at the feed's bubble point, the split drawn.")
	b.writeln("  The last two may ask what the column can't give, at its stages or its")
	b.writeln('  reflux, so a failure there is listed with its reason, not proved.')
	b.writeln('')
	b.writeln("A draw whose fluid or feed can't be built is put back: ${rejected.len} were.")
	mut kinds := map[string]int{}
	for r in rejected {
		kinds[reason_kind(r)]++
	}
	mut keys := kinds.keys()
	keys.sort()
	for k in keys {
		b.writeln('- ${k}: ${kinds[k]}')
	}
	b.writeln('')
	b.writeln('## Outcomes')
	b.writeln('')
	b.writeln('| | |')
	b.writeln('|---|---:|')
	b.writeln('| Solved, and checked again | ${t.solved} |')
	b.writeln("| A stage's liquid splits, proved by the tangent-plane test | ${t.splits} |")
	b.writeln('| (R, purity) or (recovery, recovery) refused, with its reason | ${t.refused} |')
	b.writeln('| **Unexplained** | **${t.unexplained}** |')
	b.writeln('')
	b.writeln('By family and pair:')
	b.writeln('')
	b.writeln('| Family | Pair | Cases | Solved | Splits | Refused | Unexplained |')
	b.writeln('|---|---|---:|---:|---:|---:|---:|')
	for f in [Family.hydrocarbon, .polar, .absorber] {
		for p in [Pair.d_r, .b_boilup, .r_purity, .recoveries, .none] {
			sel := outcomes.filter(it.c.family == f && it.c.pair == p)
			if sel.len == 0 {
				continue
			}
			ts := tally(sel)
			b.writeln('| ${f} | ${p} | ${sel.len} | ${ts.solved} | ${ts.splits} | ${ts.refused} | ${ts.unexplained} |')
		}
	}
	b.writeln('')
	b.writeln('## How the answers were reached')
	b.writeln('')
	solved := outcomes.filter(it.class == .solved)
	mut methods := map[string][]int{}
	for o in solved {
		// The shorter column's length apart (continuation.v).
		methods[o.method.all_before(' (')] << o.iterations
	}
	mut ms := methods.keys()
	ms.sort()
	b.writeln("| Method | Columns | Naphtali–Sandholm's iterations, median | most |")
	b.writeln('|---|---:|---:|---:|')
	for m in ms {
		its := methods[m]
		mut most := 0
		for i in its {
			most = math.max(most, i)
		}
		b.writeln('| ${m} | ${its.len} | ${median(its)} | ${most} |')
	}
	outers := solved.filter(it.outer > 0).map(it.outer)
	if outers.len > 0 {
		mut most := 0
		for i in outers {
			most = math.max(most, i)
		}
		b.writeln('')
		b.writeln("Inside-out's outer iterations, where it gave the start: median ${median(outers)}, most ${most}.")
	}
	b.writeln('')
	b.writeln('## Every case not solved')
	b.writeln('')
	unsolved := outcomes.filter(it.class != .solved)
	if unsolved.len == 0 {
		b.writeln('None.')
	} else {
		b.writeln('| Case | Family | Pair | Stages | Compounds | Class | Reason |')
		b.writeln('|---:|---|---|---:|---|---|---|')
		for o in unsolved {
			detail := o.detail.replace('|', '\\|').replace('\n', ' ')
			b.writeln('| ${o.c.index} | ${o.c.family} | ${o.c.pair} | ${o.c.config.stages} | ${o.c.names.join(', ')} | ${o.class} | ${detail} |')
		}
	}
	b.writeln('')
	b.writeln('## ChemSep')
	b.writeln('')
	if chemsep.len == 0 {
		b.writeln("ChemSep's outcomes aren't recorded: run `tools/gen_m7_chemsep.py sweep`.")
		return b.str()
	}
	b.writeln('ChemSep LITE 8.50 on the same cases (`${chemsep_path}`, from')
	b.writeln('`tools/gen_m7_chemsep.py sweep`), from its automatic start, at 1e-8, on its')
	b.writeln("library's data and its own models of the same names:")
	b.writeln('')
	b.writeln('| reflux | ChemSep converged | ChemSep failed | Not modelled |')
	b.writeln('|---|---:|---:|---:|')
	for cl in [Class.solved, .splits, .refused, .unexplained] {
		sel := outcomes.filter(it.class == cl)
		if sel.len == 0 {
			continue
		}
		mut conv := 0
		mut fail := 0
		mut skipped := 0
		for o in sel {
			cs := chemsep[o.c.index] or {
				skipped++
				continue
			}
			if !cs.modelled {
				skipped++
			} else if cs.converged {
				conv++
			} else {
				fail++
			}
		}
		b.writeln('| ${cl} | ${conv} | ${fail} | ${skipped} |')
	}
	mut why := map[string]int{}
	mut failures := map[string]int{}
	for _, cs in chemsep {
		if !cs.modelled {
			why[cs.why]++
		} else if !cs.converged {
			failures[if cs.why == '' { 'not converged in 100 iterations' } else { cs.why }]++
		}
	}
	if failures.len > 0 {
		b.writeln('')
		b.writeln("ChemSep's failures. A convergence to an empty column, some interstage flow below 1e-6 of the feed, counts as one: case 81's, in 2 iterations, had flows of 1e-7 to 1e-16 kmol/s and T jumping 185, 422, 208 K.")
		mut fs := failures.keys()
		fs.sort()
		for w in fs {
			b.writeln('- ${w}: ${failures[w]}')
		}
	}
	if why.len > 0 {
		b.writeln('')
		b.writeln('Not modelled:')
		mut ws := why.keys()
		ws.sort()
		for w in ws {
			b.writeln('- ${w}: ${why[w]}')
		}
	}
	return b.str()
}
