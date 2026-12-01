// Against ChemSep LITE 8.50 on reflux's own models (M7 step 13, criterion
// 4): tools/gen_m7_chemsep.py's `models` part solves each case with ChemSep
// at 1e-12 on its binary library's numbers, which testdata/m7_chemsep/
// components holds as reflux component files, and reads each stage's T to
// 17 digits from its log, x and y to the 10 figures its profile prints.
//
// - With constant molar overflow (ChemSep's "Enthalpy None") the two
//   programs solve the same equations on the same K values, so they agree
//   to ChemSep's ln φ, PR's to 1.5e-8 (step 0): every T to 1e-6 K and every
//   x to 1e-8, criterion 4's amended bounds.
// - With the equation of state's enthalpies, by state, each difference
//   recorded as a number that can't grow.
import columns
import columns.idealised
import components
import flash
import json2
import math
import os
import thermo

const data = os.join_path(@VMODROOT, 'testdata', 'm7_chemsep.json')
const extra = os.join_path(@VMODROOT, 'testdata', 'm7_chemsep', 'components')

fn field(m map[string]json2.Any, key string) json2.Any {
	return m[key] or { panic('no ${key}') }
}

fn floats(a json2.Any) []f64 {
	return a.as_array().map(it.f64())
}

// A case's column on reflux, its fluid on ChemSep's library numbers: the
// cubic itself, or the model's K values with constant molar overflow. The
// γ–φ fluid is ChemSep's DECHEMA: NRTL on the bank's pairs, the vapour
// pressure's correlation, an ideal gas, no Poynting factor.
fn column(c map[string]json2.Any, scaled bool) !(columns.Column, thermo.Fluid) {
	db := components.open(components.data_root(), [extra])!
	cas := field(c, 'cas').as_array().map(it.str())
	model := field(c, 'model').str()
	cubic := match model {
		'PR' { db.fluid(.pr, cas)! }
		'SRK' { db.fluid(.srk, cas)! }
		else { db.gamma_phi(cas, liquid: .nrtl, poynting: false)!.fluid }
	}
	cmo := field(c, 'enthalpy').str() == 'none'
	flows := floats(field(c, 'flows'))
	mut total := 0.0
	for f in flows {
		total += f
	}
	p := field(c, 'P').f64()
	t := field(c, 'T_feed').f64()
	mut h := 0.0
	mut fl := cubic
	if cmo {
		// A subcooled liquid (each case's feed is) has q = 1 with constant
		// molar overflow: −λ a mole, whatever its T. λ doesn't move the
		// answer, but the flashes and Newton take K's T-dependence from it,
		// so it's near each mixture's latent heat: methanol–water's
		// bubble points in the start don't converge on 20 kJ/mol.
		lambda := if model == 'NRTL' { 4e4 } else { 2e4 }
		fl = thermo.new_phase_fluid(idealised.Cmo{
			inner:  cubic.model
			lambda: lambda
		}, idealised.gases(cas.len, 0.0))!
		h = -lambda * total
		r := flash.pt(cubic.model, t, p, flows.map(it / total))!
		assert r.phases.len == 1 && r.phases[0].label == .liquid
	} else {
		if scaled {
			fl = thermo.new_phase_fluid(idealised.ScaledDeparture{
				inner: cubic.model
				f:     chemsep_r / thermo.r_gas
			}, cubic.ideal)!
		}
		r := flash.pt(fl.model, t, p, flows.map(it / total))!
		for ph in r.phases {
			h += ph.fraction * total * fl.props(ph.state).h
		}
	}
	col := columns.new_column(fl, columns.Config{
		stages:    field(c, 'stages').int()
		condenser: .total
		reboiler:  .partial
		feeds:     [
			columns.Feed{
				name:  'feed'
				stage: field(c, 'feed_stage').int()
				flows: flows
				h:     h
				p:     p
			},
		]
		pressure:  columns.Pressure{
			top: p
		}
		specs:     ['reflux_ratio = ${field(c, 'R').f64()}',
			'bottoms.F = ${field(c, 'B').f64()} mol/s']
	})!
	return col, fl
}

// The worst differences of a case: |ΔT| (K) and |Δx|, |Δy| over every stage
// and component.
struct Gaps {
	t f64
	x f64
	y f64
}

fn gaps(c map[string]json2.Any, scaled bool) !Gaps {
	col, _ := column(c, scaled)!
	sol := col.solve()!
	ts := floats(field(c, 'T'))
	xs := field(c, 'x').as_array().map(floats(it))
	ys := field(c, 'y').as_array().map(floats(it))
	assert ts.len == col.n
	mut g := Gaps{}
	for j in 0 .. col.n {
		mut lt := 0.0
		mut vt := 0.0
		for k in 0 .. col.c {
			lt += sol.x[col.l_at(j, k)]
			vt += sol.x[col.v_at(j, k)]
		}
		dt := math.abs(sol.x[col.t_at(j)] - ts[j])
		mut dx := 0.0
		mut dy := 0.0
		for k in 0 .. col.c {
			dx = math.max(dx, math.abs(sol.x[col.l_at(j, k)] / lt - xs[k][j]))
			dy = math.max(dy, math.abs(sol.x[col.v_at(j, k)] / vt - ys[k][j]))
		}
		g = Gaps{math.max(g.t, dt), math.max(g.x, dx), math.max(g.y, dy)}
	}
	return g
}

fn cases() []map[string]json2.Any {
	raw := (json2.decode[json2.Any](os.read_file(data) or { panic(err) }) or { panic(err) }).as_map()
	return field(raw, 'cases').as_array().map(it.as_map())
}

// Constant molar overflow: the same equations on the same K values, every T
// to 1e-6 K and every x and y to 1e-8 (criterion 4 as amended in step 0).
fn test_constant_molar_overflow() {
	mut seen := 0
	for c in cases() {
		if field(c, 'enthalpy').str() != 'none' {
			continue
		}
		g := gaps(c, false) or { panic('${field(c, 'name').str()}: ${err}') }
		println('${field(c, 'name').str()} none: T ${g.t:.2e} K, x ${g.x:.2e}, y ${g.y:.2e}')
		assert g.t <= 1e-6, '${field(c, 'name').str()}: T ${g.t}'
		assert g.x <= 1e-8 && g.y <= 1e-8, '${field(c, 'name').str()}: x ${g.x}, y ${g.y}'
		seen++
	}
	assert seen == 3
}

// ChemSep's gas constant in its enthalpy departures, 8314.3 J/(kmol·K):
// its log of each enthalpy call gives the ideal-gas part to the last digit
// it prints and every departure 1.956e-5 below reflux's, the ratio of the
// two R (step 13; step 0 tried 8.314 and 8.3144).
const chemsep_r = 8.3143

// The equation of state's enthalpies, by state. Reflux's own differ from
// ChemSep's by 3.4e-5 K (both cubics), numbers that can't grow; with the
// departures scaled to ChemSep's R the two agree as with constant molar
// overflow, to ChemSep's ln φ, so that R is the whole difference.
const eos_bounds = {
	'pr_depropanizer':  Gaps{3.5e-5, 6.7e-7, 5.0e-7}
	'srk_depropanizer': Gaps{3.5e-5, 6.7e-7, 5.0e-7}
}

fn test_the_equation_of_states_enthalpies() {
	mut seen := 0
	for c in cases() {
		if field(c, 'enthalpy').str() != 'eos' {
			continue
		}
		name := field(c, 'name').str()
		g := gaps(c, false) or { panic('${name}: ${err}') }
		println('${name} eos: T ${g.t:.2e} K, x ${g.x:.2e}, y ${g.y:.2e}')
		b := eos_bounds[name] or { panic('no bound for ${name}') }
		assert g.t <= b.t && g.x <= b.x && g.y <= b.y, '${name}: ${g}'
		s := gaps(c, true) or { panic('${name}: ${err}') }
		println("${name} eos at ChemSep's R: T ${s.t:.2e} K, x ${s.x:.2e}, y ${s.y:.2e}")
		assert s.t <= 1e-6 && s.x <= 1e-8 && s.y <= 1e-8, "${name} at ChemSep's R: ${s}"
		seen++
	}
	assert seen == 2
}
