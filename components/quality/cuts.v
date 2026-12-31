module quality

import components
import math
import os
import thermo
import transport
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

// cut_transport are the estimates of a cut's transport measured, each a quantity at its
// Tr's or its T's.
const cut_transport = ["The liquid's viscosity at 300 K", "The liquid's viscosity at 350 K",
	"The liquid's viscosity at 0.7 Tc", "The gas's viscosity at 500 K", 'Surface tension at 300 K',
	"The liquid's density at 0.7 Tc"]

// transport_errors is cut_errors for the transport (D11, amended in step 12): only where
// the compound's own correlation is inside its range.
fn transport_errors(db components.Database, used [][]string) ![]CutError {
	mut out := []CutError{len: cut_transport.len}
	for h in used {
		r := db.find(h[0])!
		tb := r.constants.tb or { continue }
		sg := r.parameters.specific_gravity or { continue }
		made := components.characterise(name: r.name, tb: tb, sg: sg)!.record().transport_pure()!
		own := r.transport_pure()!
		for k, x in [At{.liquid_viscosity, 300.0}, At{.liquid_viscosity, 350.0},
			At{.liquid_viscosity, 0.7 * own.tc}, At{.vapour_viscosity, 500.0},
			At{.surface_tension, 300.0}, At{.liquid_density, 0.7 * own.tc}] {
			got := made.value(x.q, x.t) or { continue }
			want := own.value(x.q, x.t) or { continue }
			if want.in_range {
				// By mass: a density by moles has the molar mass's error in it.
				by := if x.q == .liquid_density { made.mw / own.mw } else { 1.0 }
				out[k].add(got.value * by / want.value - 1.0, r.name)
			}
		}
	}
	return out
}

struct At {
	q transport.Quantity
	t f64
}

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
	o << ''
	o << "And of a cut's transport (its D11, as step 12 has it), at temperatures inside each"
	o << "compound's own correlation. Twu fitted the n-alkanes first and then what's denser."
	o << ''
	o << '| Estimate | Compounds | Mean error | Worst | Of |'
	o << '|---|---|---|---|---|'
	for k, e in transport_errors(db, f.hydrocarbons.used)! {
		o << '| ${cut_transport[k]} | ${e.n} | ${f2(100.0 * e.sum / f64(e.n))}% | ${signed('${f2(100.0 * e.worst)}%')} | ${md(e.name)} |'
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
