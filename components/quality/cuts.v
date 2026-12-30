module quality

import components
import math
import os
import thermo
import x.json2

// CutFixture is what testdata/m16_cuts.json says of the hydrocarbons a petroleum cut's
// estimates are measured on: each one's CAS number, name and family, and those left out,
// each with why.
struct CutFixture {
	hydrocarbons struct {
		used     [][]string
		left_out [][]string
	}
}

// CutError is how far an estimate is from the compounds' own values.
struct CutError {
mut:
	n     int
	sum   f64
	worst f64
	name  string
}

fn (mut e CutError) add(x f64, name string) {
	e.n++
	e.sum += math.abs(x)
	if math.abs(x) > math.abs(e.worst) {
		e.worst = x
		e.name = name
	}
}

// cut_quantities are the estimates measured, in the order the report has them.
const cut_quantities = ['Molar mass', 'Tc', 'Pc', 'ω', "The gas's Cp at 300 K", "The gas's Cp at 600 K",
	"The gas's Cp at 900 K", "PR's vapour pressure at the boiling point",
	"PR's vapour pressure 50 K below it"]

// cut_errors takes each hydrocarbon for a cut, by its boiling point and specific gravity
// alone, and compares what's estimated with what its file has.
fn cut_errors(db components.Database, used [][]string) ![]CutError {
	mut out := []CutError{len: cut_quantities.len}
	for h in used {
		r := db.find(h[0])!
		tb := r.constants.tb or { return error('${r.name} has no boiling point') }
		sg := r.parameters.specific_gravity or { return error('${r.name} has no specific gravity') }
		cut := components.characterise(name: r.name, tb: tb, sg: sg)!
		made, own := cut.record(), r.component()!
		out[0].add(cut.mw / own.mw - 1.0, r.name)
		out[1].add(cut.tc / own.tc - 1.0, r.name)
		out[2].add(cut.pc / own.pc - 1.0, r.name)
		out[3].add(cut.omega - own.omega, r.name)
		gas, own_gas := made.ideal_gas()!, r.ideal_gas()!
		for k, t in [300.0, 600.0, 900.0] {
			out[4 + k].add(gas.cp.cp(t) / own_gas.cp.cp(t) - 1.0, r.name)
		}
		pv := r.property('vapor_pressure') or { continue }
		cubic := thermo.new_cubic(.pr, [made.component()!])!
		for k, t in [tb, tb - 50.0] {
			if pv.c.in_range(t) {
				p := thermo.saturation_pressure(cubic, t)!
				out[7 + k].add(p / pv.at(t).value - 1.0, r.name)
			}
		}
	}
	return out
}

// cut_lines is the report's section on a petroleum cut's estimates (M16's D9), and on
// what measuring them found in the compounds' own data.
fn cut_lines(db components.Database) ![]string {
	path := os.join_path(@VMODROOT, 'testdata', 'm16_cuts.json')
	f := json2.decode[CutFixture](os.read_file(path)!)!
	errors := cut_errors(db, f.hydrocarbons.used)!
	mut o := []string{}
	o << ''
	o << "## Petroleum cuts' estimates (M16)"
	o << ''
	o << "How far a cut's estimates (M16's D9) are from a real compound's values:"
	o << 'each of ${f.hydrocarbons.used.len} hydrocarbons that boil at 300 K or above, taken for a cut'
	o << 'by its boiling point and specific gravity alone. The errors in Tc, Pc and'
	o << 'ω mostly cancel in the vapour pressure, which is what a flash rests on. A'
	o << "short diene or alkyne has the worst heat capacity, and no oil's cut is one."
	o << ''
	o << '| Estimate | Compounds | Mean error | Worst | Of |'
	o << '|---|---|---|---|---|'
	for k, e in errors {
		mean := e.sum / f64(e.n)
		// ω's own errors are differences, since it can be near 0.
		a, b := if cut_quantities[k] == 'ω' {
			f3(mean), signed(f3(e.worst))
		} else {
			'${f2(100.0 * mean)}%', signed('${f2(100.0 * e.worst)}%')
		}
		o << '| ${cut_quantities[k]} | ${e.n} | ${a} | ${b} | ${md(e.name)} |'
	}
	faults := f.hydrocarbons.left_out.filter(!it[2].starts_with('no liquid density'))
	o << ''
	o << "### Hydrocarbons whose own data don't agree (${faults.len})"
	o << ''
	o << 'Found measuring them, and left out above. Nothing here is fixed. Another'
	o << '${f.hydrocarbons.left_out.len - faults.len} have no liquid density at 60 °F to check their specific gravity by.'
	o << ''
	o << '| CAS | Compound | What |'
	o << '|---|---|---|'
	for x in faults {
		o << '| ${x[0]} | ${md(x[1])} | ${md(x[2].replace('60 F', '60 °F'))} |'
	}
	return o
}
