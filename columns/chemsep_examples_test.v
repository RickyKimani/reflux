// Against ChemSep LITE 8.50's own examples (M7 step 13, criterion 4 as
// amended in step 13): tools/gen_m7_chemsep.py's `examples` part reads
// each shipped equilibrium column reflux can model into its setup (its
// compounds by CAS, on ChemSep's library numbers in testdata/m7_chemsep/
// components; its model with the file's own kᵢⱼ or pairs; its feeds,
// draws, heaters, pressures and two end specs) and solves it with ChemSep
// at 1e-12 twice: on its own settings, and on its K values alone (enthalpy
// None, the vapour pressure's T correlation, reflux's).
//
// - On its K values alone the two programs solve the same equations on the
//   same K values, so they agree as criterion 4's own cases do.
// - On its own settings ChemSep's enthalpies are its own models (an ideal
//   gas less a ΔHvap correlation, "Excess" or "Ideal"; or the equation of
//   state's), and its vapour pressures may be Antoine's: each case's
//   difference is recorded by state, explained once for each model.
import columns
import columns.idealised
import components
import flash
import json2
import math
import os
import thermo

const examples_data = os.join_path(@VMODROOT, 'testdata', 'm7_chemsep_examples.json')
const examples_extra = os.join_path(@VMODROOT, 'testdata', 'm7_chemsep', 'components')

// ChemSep's R in its equations of state's departures (step 13).
const chemsep_departure_r = 8.3143

fn ex_field(m map[string]json2.Any, key string) json2.Any {
	return m[key] or { panic('no ${key}') }
}

fn ex_floats(a json2.Any) []f64 {
	return a.as_array().map(it.f64())
}

fn ex_cases() []map[string]json2.Any {
	raw := (json2.decode[json2.Any](os.read_file(examples_data) or { panic(err) }) or { panic(err) }).as_map()
	return ex_field(raw, 'cases').as_array().map(it.as_map())
}

// base_fluid is a case's model on reflux: a cubic with the file's kᵢⱼ alone,
// or γ–φ as ChemSep's DECHEMA (an ideal gas, γ, the vapour pressure's
// correlation, no Poynting factor) with the file's pairs.
fn base_fluid(db components.Database, m map[string]json2.Any) !thermo.Fluid {
	cas := ex_field(m, 'cas').as_array().map(it.str())
	kind := ex_field(m, 'kind').str()
	if kind in ['PR', 'SRK'] {
		mut kij := []components.Kij{}
		for row in ex_field(m, 'kij').as_array() {
			r := row.as_array()
			kij << components.Kij{
				cas1: cas[r[0].int()]
				cas2: cas[r[1].int()]
				k:    r[2].f64()
			}
		}
		return db.fluid(if kind == 'PR' { .pr } else { .srk }, cas, kij: false, overrides: kij)!
	}
	liquid := ex_field(m, 'liquid').str()
	mut pairs := []components.PairOverride{}
	for p in ex_field(m, 'pairs').as_array() {
		pm := p.as_map()
		pairs << components.PairOverride{
			a:     ex_field(pm, 'a').str()
			b:     ex_field(pm, 'b').str()
			texts: ex_field(pm, 'texts').as_array().map(it.str())
		}
	}
	if liquid == 'ideal' {
		// An ideal solution: NRTL with every pair at zero.
		for i in 0 .. cas.len {
			for j in i + 1 .. cas.len {
				pairs << components.PairOverride{
					a:     cas[i]
					b:     cas[j]
					texts: ['0', '0', '0.3']
				}
			}
		}
	}
	lm := match liquid {
		'unifac' { components.LiquidModel.unifac }
		'uniquac' { components.LiquidModel.uniquac }
		'wilson' { components.LiquidModel.wilson }
		else { components.LiquidModel.nrtl }
	}
	return db.gamma_phi(cas, liquid: lm, poynting: false, pairs: pairs)!.fluid
}

// ExampleColumn is a case's column on reflux and the fluid it's on.
struct ExampleColumn {
	col columns.Column
	fl  thermo.Fluid
}

// example_column is a case's column: on its K values alone with constant
// molar overflow (−λ a mole of liquid), or on reflux's own model.
fn example_column(c map[string]json2.Any, k_alone bool) !ExampleColumn {
	db := components.open(components.data_root(), [examples_extra])!
	m := ex_field(c, 'model').as_map()
	base := base_fluid(db, m)!
	nc := ex_field(m, 'cas').as_array().len
	gamma := ex_field(m, 'kind').str() == 'gamma_phi'
	// λ doesn't move the answer, but Newton takes K's T-dependence from it, so it's near
	// the mixture's latent heat. Trays with an efficiency have only Newton, and the PR
	// depropanizer's 70 % trays take 14 to 15 kJ/mol.
	lambda := if gamma {
		4e4
	} else if 'efficiency' in c {
		1.5e4
	} else {
		2e4
	}
	// An example whose own enthalpy is None is constant molar overflow on
	// its own settings too, its vapour pressures then all that differs.
	cmo := k_alone || ex_field(c, 'enthalpy').str() == 'None'
	mut fl := base
	if cmo {
		fl = thermo.new_phase_fluid(idealised.Cmo{
			inner:  base.model
			lambda: lambda
		}, idealised.gases(nc, 0.0))!
	} else if !gamma {
		// A cubic's enthalpies, "Excess" or the equation of state's alike,
		// are its departures, ChemSep's taken with R = 8.3143.
		fl = thermo.new_phase_fluid(idealised.ScaledDeparture{
			inner: base.model
			f:     chemsep_departure_r / thermo.r_gas
		}, base.ideal)!
	}
	mut feeds := []columns.Feed{}
	for k, fa in ex_field(c, 'feeds').as_array() {
		feeds << feed_parts(c, fa.as_map(), k, base, fl, cmo, lambda)!
	}
	mut draws := []columns.Draw{}
	for k, da in ex_field(c, 'draws').as_array() {
		d := da.as_map()
		draws << columns.Draw{
			name:  'side${k + 1}'
			stage: ex_field(d, 'stage').int()
			phase: if ex_field(d, 'phase').str() == 'liquid' { .liquid } else { .vapour }
			rate:  ex_field(d, 'rate').f64()
		}
	}
	mut heaters := []columns.Heater{}
	for k, ha in ex_field(c, 'heaters').as_array() {
		hm := ha.as_map()
		heaters << columns.Heater{
			name:  'heater${k + 1}'
			stage: ex_field(hm, 'stage').int()
			duty:  ex_field(hm, 'duty').f64()
		}
	}
	pm := ex_field(c, 'pressure').as_map()
	mut keys := map[string]int{}
	for i in 0 .. nc {
		keys['c${i + 1}'] = i
	}
	cond := match ex_field(c, 'condenser').str() {
		'total' { columns.Condenser.total }
		'partial' { columns.Condenser.partial }
		'partial_mixed' { columns.Condenser.partial_mixed }
		else { columns.Condenser.none }
	}
	col := columns.new_column(fl, columns.Config{
		stages:     ex_field(c, 'stages').int()
		condenser:  cond
		reboiler:   if ex_field(c, 'reboiler').str() == 'partial' {
			columns.Reboiler.partial
		} else {
			columns.Reboiler.none
		}
		feeds:      feeds
		draws:      draws
		heaters:    heaters
		pressure:   columns.Pressure{
			top:       ex_field(pm, 'top').f64()
			condenser: (pm['condenser'] or { json2.Any(0.0) }).f64()
			bottom:    (pm['bottom'] or { json2.Any(0.0) }).f64()
			drop:      (pm['drop'] or { json2.Any(0.0) }).f64()
		}
		specs:      ex_field(c, 'specs').as_array().map(it.str())
		keys:       keys
		// Only the cases with Murphree efficiencies have one (M16's step 11).
		efficiency: (c['efficiency'] or { json2.Any(1.0) }).f64()
	})!
	return ExampleColumn{col, fl}
}

// feed_parts is a feed as ChemSep enters it: flashed at its stage's
// pressure, adiabatically (isothermally at its T on K values alone, where
// it has no enthalpy, or at its own vapour fraction if it's given by one),
// and split, its vapour onto the stage above and its liquid onto its stage
// ("split"; "split-below", its vapour onto its stage and its liquid onto
// the stage below). Seader's 1-12 on K values alone is all vapour at its
// stage's 20.13 bar and all liquid at its own 20.27 bar, and Wankat's 5D11
// and 5D13, partly vapour, agree to 2e-8 K only so.
fn feed_parts(c map[string]json2.Any, f map[string]json2.Any, k int, base thermo.Fluid, fl thermo.Fluid, k_alone bool, lambda f64) ![]columns.Feed {
	flows := ex_floats(ex_field(f, 'flows'))
	mut total := 0.0
	for v in flows {
		total += v
	}
	z := flows.map(it / total)
	stage := ex_field(f, 'stage').int()
	ps := stage_p(c, stage)
	by_v := ex_field(f, 'state').str() == 'p & V'
	p := ex_field(f, 'P').f64()
	r := if k_alone {
		if by_v {
			flash.pvf(base.model, p, ex_field(f, 'V').f64(), z)!
		} else {
			flash.pt(base.model, ex_field(f, 'T').f64(), ps, z)!
		}
	} else {
		// The feed's enthalpy at its own state, then adiabatically at the
		// stage's pressure.
		at := if by_v {
			flash.pvf(base.model, p, ex_field(f, 'V').f64(), z)!
		} else {
			flash.pt(base.model, ex_field(f, 'T').f64(), p, z)!
		}
		mut h := 0.0
		for ph in at.phases {
			h += ph.fraction * fl.props(ph.state).h
		}
		flash.ph(fl, ps, h, z)!
	}
	below := ex_field(f, 'split').str() == 'split-below'
	n := ex_field(c, 'stages').int()
	mut out := []columns.Feed{}
	for ph in r.phases {
		vap := ph.label == .vapor
		nf := ph.state.n.map(it * total * ph.fraction / sum_of(ph.state.n))
		mut to := stage
		if vap && !below {
			// Onto the stage above; above the top stage, out with its
			// vapour, never meeting a stage (Seader's 10-41, a stripper fed
			// part vapour at its top).
			if stage == 1 {
				continue
			}
			to = stage - 1
		} else if !vap && below {
			// And below the bottom stage, out with its liquid (Seader's 10-39 with its
			// gas cold: ChemSep's products are short of its feeds by just that).
			if stage == n {
				continue
			}
			to = stage + 1
		}
		out << columns.Feed{
			name:  'feed${k + 1}${if vap { 'v' } else { 'l' }}'
			stage: to
			flows: nf
			// With constant molar overflow a liquid's H is −λ a mole at any
			// T, so a feed at exactly that has no T for the start's PH flash:
			// a vapour fraction of 1e-12 makes it its bubble point.
			h:     if k_alone {
				if vap { 0.0 } else { -lambda * sum_of(nf) * (1.0 - 1e-12) }
			} else {
				fl.props(ph.state).h * sum_of(nf)
			}
			p:     ps
		}
	}
	return out
}

// reference is ChemSep's answer to compare with: on K values alone, or on
// its own settings with the library's vapour pressure and ideal-gas Cp
// where those differ from the file's (Antoine's; Reid, Prausnitz and
// Poling's polynomial), so that what's left is the enthalpy model.
fn reference(c map[string]json2.Any, k_alone bool) map[string]json2.Any {
	if k_alone {
		return ex_field(c, 'k_values').as_map()
	}
	m := c['own_matched'] or { json2.Any(json2.null) }
	if m is map[string]json2.Any {
		return m
	}
	return ex_field(c, 'own').as_map()
}

struct ExampleGaps {
	t f64
	x f64
	y f64
}

fn example_gaps(c map[string]json2.Any, k_alone bool) !ExampleGaps {
	ec := example_column(c, k_alone)!
	col := ec.col
	ref := reference(c, k_alone)
	sol := col.solve()!

	ts := ex_floats(ex_field(ref, 'T'))
	xs := ex_field(ref, 'x').as_array().map(ex_floats(it))
	ys := ex_field(ref, 'y').as_array().map(ex_floats(it))
	assert ts.len == col.n
	mut g := ExampleGaps{}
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
		for k, i in col.active {
			dx = math.max(dx, math.abs(sol.x[col.l_at(j, k)] / lt - xs[i][j]))
			dy = math.max(dy, math.abs(sol.x[col.v_at(j, k)] / vt - ys[i][j]))
		}
		g = ExampleGaps{math.max(g.t, dt), math.max(g.x, dx), math.max(g.y, dy)}
	}
	return g
}

fn sum_of(a []f64) f64 {
	mut t := 0.0
	for v in a {
		t += v
	}
	return t
}

// stage_p is stage's pressure as the column lays it out: the condenser's on
// stage 1, the top's on the first stage below it, linear to the bottom's or
// by a drop a stage.
fn stage_p(c map[string]json2.Any, stage int) f64 {
	pm := ex_field(c, 'pressure').as_map()
	top := ex_field(pm, 'top').f64()
	n := ex_field(c, 'stages').int()
	first := if ex_field(c, 'condenser').str() == 'none' { 1 } else { 2 }
	if stage < first {
		return (pm['condenser'] or { json2.Any(top) }).f64()
	}
	if b := pm['bottom'] {
		return top + (b.f64() - top) * f64(stage - first) / f64(n - first)
	}
	if d := pm['drop'] {
		return top + d.f64() * f64(stage - first)
	}
	return top
}

// Bound is how far reflux may be from ChemSep: |ΔT| (K), |Δx|, |Δy|.
struct Bound {
	t f64
	x f64
	y f64
}

// criterion 4's bounds (as amended in step 0), where both programs solve
// the same equations on the same numbers.
const same = Bound{1e-6, 1e-8, 1e-8}

// held are the examples' measured gaps that criterion 4's bounds don't
// cover, rounded up, as numbers that can't grow: by file, then on K values
// alone (true) or on the example's own settings.
// - On K values alone and the cubics' own settings, four examples agree only
//   to 4e-6 to 3e-5 K, their gaps spread over the stages and largest near
//   a feed (15-28's 9.2e-6 K at its feed stage): unexplained below that.
// - On their own settings the γ–φ examples' enthalpies are ChemSep's
//   DECHEMA model: the ideal gas less a ΔHvap correlation ("Ideal"), plus
//   Hᴱ ("Excess"), where reflux's come from each Pˢᵃᵗ's slope and γ's
//   T-derivative. With the vapour pressure and Cp matched and enthalpy None
//   they agree to 2.3e-11 K, so the enthalpy model is what's left.
const held = {
	'HSFIG15-.sep':                                           {
		true:  Bound{2.5e-5, 1.8e-7, 3.6e-7}
		false: Bound{2.9e-6, 1.6e-8, 4.3e-8}
	}
	'Seader_Ex_10-41_Reboiled_Stripper.sep':                  {
		true:  Bound{2.9e-5, 1.3e-7, 2.2e-7}
		false: Bound{2.6e-5, 7.5e-8, 2.5e-7}
	}
	'Seader_Ex_15-28.sep':                                    {
		true:  Bound{1.1e-5, 1.1e-7, 2.7e-7}
		false: Bound{1.1e-6, 1.4e-8, 5.2e-8}
	}
	'mawe.sep':                                               {
		true:  Bound{5e-6, 1.1e-7, 1.1e-7}
		false: Bound{0.196, 6.5e-3, 1.57e-2}
	}
	'C7-MEK.sep':                                             {
		false: Bound{2.9e-2, 8e-4, 9.6e-4}
	}
	'Extractive_Distillation_UNIFAC.sep':                     {
		false: Bound{0.217, 1.16e-2, 1.15e-2}
	}
	'MeOH-EtOH-Chloroform.sep':                               {
		false: Bound{9.4e-3, 6.4e-4, 5.2e-4}
	}
	'Seader_Ex_11_4_Extractive_Distillation.sep':             {
		false: Bound{3.03e-2, 1.44e-3, 1.24e-3}
	}
	'Seader_Ex_11_6_Homogeneous_Azeotropic_Distillation.sep': {
		false: Bound{0.206, 9.3e-3, 7.3e-3}
	}
	// Solved since M12's step 15 (a trial with no state taken as absent; PH's
	// start below a correlation's floor), refused before: on K values alone
	// ChemSep's answer to `same`, on its own settings this.
	'Seader_Ex_15-30.sep':                                    {
		false: Bound{0.137, 4.38e-3, 9.72e-4}
	}
	'Wankat_Ex_4-3_Binary_Distillation.sep':                  {
		false: Bound{1.86e-2, 1.56e-3, 7e-4}
	}
	'Wankat_Ex_5-1EX.sep':                                    {
		false: Bound{1.86e-2, 1.56e-3, 7e-4}
	}
	'Wankat_Ex_5-3.sep':                                      {
		false: Bound{2.45e-2, 2.05e-3, 8.4e-4}
	}
	'Wankat_Ex_5D13B.sep':                                    {
		false: Bound{3.7e-3, 2e-4, 1.93e-4}
	}
	'Wankat_Ex_7D3.sep':                                      {
		false: Bound{4.76e-2, 3.43e-3, 3.3e-3}
	}
}

// refused are the examples reflux doesn't solve, each with the reason its
// error must give ('' for any), on K values alone (true) or its own settings.
// - Phenol's vapour pressure is fitted from 310.45 K, and C6-Phenol's feeds
//   are colder.
// - Seader's 15-9EX on K values alone: a bubble point in the start, on the
//   constant-molar-overflow test model, whose ∂ln φ/∂T is the overflow's
//   λ/RT², not the model's, so Newton converges slowly and stops at 2.3e-10.
// - Seader's 10-39 absorber on K values alone, and Wankat's 6D1 both ways:
//   reflux's strategy doesn't reach ChemSep's answer, which Newton
//   converges to from ChemSep's profile for 6D1 (10 iterations) but not for
//   10-39 (a block singular there). 6D1's purity spec is met at two reflux
//   ratios: given D, reflux reaches the other answer, 8 K from ChemSep's.
const refused = {
	'C6-Phenol.sep':                {
		true:  "Phenol's vapour pressure is fitted from"
		false: "Phenol's vapour pressure is fitted from"
	}
	'Seader_Ex_15-9EX.sep':         {
		true: 'the bubble point'
	}
	'Seader_Ex_10-39_Absorber.sep': {
		true: ''
	}
	'Wankat_Ex_6D1.sep':            {
		true:  ''
		false: ''
	}
}

fn test_the_examples() {
	cs := ex_cases()
	assert cs.len == 26
	for c in cs {
		name := ex_field(c, 'file').str()
		for k_alone in [true, false] {
			what := '${name} ${if k_alone { 'on K values alone' } else { 'on its own settings' }}'
			if why := (refused[name] or { map[bool]string{} })[k_alone] {
				example_gaps(c, k_alone) or {
					assert err.msg().contains(why), '${what}: ${err.msg()}'
					continue
				}
				assert false, '${what} is solved: take it out of refused'
			}
			g := example_gaps(c, k_alone) or { panic('${what}: ${err.msg()}') }
			b := (held[name] or { map[bool]Bound{} })[k_alone] or { same }
			assert g.t <= b.t && g.x <= b.x && g.y <= b.y, '${what}: ${g}, not within ${b}'
		}
	}
}

// Trays with a Murphree efficiency as ChemSep takes it (M16's criterion 5;
// tools/gen_m16_trays.py): Seader's exercise 8-27, which ChemSep ships at 50 %; the
// absorber of its 10-39 at 50 %, as it is and with its gas cold enough that part of it
// is liquid, so that what rises into the bottom tray isn't all of the feed; and the PR
// depropanizer of M7 at 70 %.
fn test_trays_with_an_efficiency() {
	raw := (json2.decode[json2.Any](os.read_file(os.join_path(@VMODROOT, 'testdata', 'm16_trays.json')) or {
		panic(err)
	}) or { panic(err) }).as_map()
	mut seen := []string{}
	for a in ex_field(raw, 'chemsep').as_array() {
		c := a.as_map()
		name := ex_field(c, 'file').str()
		for k_alone in [true, false] {
			if ex_field(c, if k_alone { 'k_values' } else { 'own' }) is json2.Null {
				continue
			}
			what := '${name} ${if k_alone { 'on K values alone' } else { 'on its own settings' }}'
			g := example_gaps(c, k_alone) or { panic('${what}: ${err.msg()}') }
			b := (trays_held[name] or { map[bool]Bound{} })[k_alone] or { same }
			assert g.t <= b.t && g.x <= b.x && g.y <= b.y, '${what}: ${g}, not within ${b}'
			seen << what
		}
	}
	assert seen.len == 6
}

// trays_held are the gaps `same` doesn't cover, as `held` has M7's: 8-27's vapour
// pressures on its own settings are Antoine's, and the cold absorber's gap is of the size
// of four of M7's cubics'.
const trays_held = {
	'Seader_Ex_8-27.sep':            {
		false: Bound{0.231, 2.5e-3, 2.02e-3}
	}
	'absorber, its gas part liquid': {
		false: Bound{2.7e-6, 6e-8, 6.1e-8}
	}
}

// Every shipped example not compared has its reason (22 of 48).
fn test_what_isnt_modelled() {
	raw := (json2.decode[json2.Any](os.read_file(examples_data) or { panic(err) }) or { panic(err) }).as_map()
	skipped := ex_field(raw, 'not_modelled').as_array().map(it.as_map())
	assert skipped.len == 22
	for k in skipped {
		assert ex_field(k, 'why').str() != ''
	}
}
