module columns

import columns.idealised
import components
import flash
import math
import thermo

// Step 7: D11's configurations, each solved by D7's strategy and checked
// from scratch (D9): absorbers and strippers, a reboiled absorber and a
// refluxed stripper, partial and mixed condensers, subcooled reflux, side
// draws and heaters, on PR and on a γ–φ fluid; Kremser on constant K; and
// ChemSep's acetone absorber, NRTL with nitrogen by Henry's law.

// feed_at is a feed of the given flows at (T, P), its enthalpy by a PT
// flash, or a vapour's where the flash can't take it (no liquid can be had:
// the acetone absorber's air, nitrogen with no water for its Henry's law).
fn feed_at(fluid thermo.Fluid, name string, stage int, t f64, p f64, flows []f64) !Feed {
	total := sum(flows)
	mut h := 0.0
	if r := flash.pt(fluid.model, t, p, flows.map(it / total)) {
		for ph in r.phases {
			h += ph.fraction * total * fluid.props(ph.state).h
		}
	} else {
		h = fluid.props(fluid.model.phase(t, p, flows, .vapor)!).h
	}
	return Feed{
		name:  name
		stage: stage
		flows: flows
		h:     h
		p:     p
	}
}

// Kremser's equation on constant K: a trace solute between a carrier gas
// that doesn't dissolve and a solvent that doesn't evaporate, L and V
// constant but for the trace, absorbed by (A^(N+1) − A)/(A^(N+1) − 1),
// A = L/(KV), and N/(N + 1) at A = 1. Measured within 1.1e-6 (the trace's
// own share of L/V, 1e-6), for A from 0.5 to 3 and N from 1 to 12.
fn test_kremser() {
	for n in [1, 5, 12] {
		for a in [0.5, 1.0, 1.5, 3.0] {
			// L = 100, V = 80, so K = L/(A·V).
			k := 100.0 / (a * 80.0)
			fluid := thermo.new_phase_fluid(idealised.ConstK{
				comps: idealised.components(3)
				k:     [1e6, k, 1e-6]
			}, idealised.gases(3, 30.0))!
			gas := [80.0, 8e-5, 0.0]
			liquid := [0.0, 0.0, 100.0]
			st := fluid.model.phase(300.0, 1e5, gas, .vapor)!
			sl := fluid.model.phase(300.0, 1e5, liquid, .liquid)!
			col := new_column(fluid, Config{
				stages:    n
				condenser: .none
				reboiler:  .none
				feeds:     [Feed{
					name:  'solvent'
					stage: 1
					flows: liquid
					h:     fluid.props(sl).h
				}, Feed{
					name:  'gas'
					stage: n
					flows: gas
					h:     fluid.props(st).h
				}]
				pressure:  Pressure{
					top: 1e5
				}
			})!
			sol := col.solve()!
			out := sol.products.filter(it.name == 'vapour')[0].flows[1]
			absorbed := 1.0 - out / gas[1]
			want := if a == 1.0 {
				f64(n) / f64(n + 1)
			} else {
				(math.pow(a, f64(n + 1)) - a) / (math.pow(a, f64(n + 1)) - 1.0)
			}
			assert math.abs(absorbed - want) <= 2e-6, 'N ${n}, A ${a}: ${absorbed} against ${want}'
		}
	}
}

fn pr_fluid(cas []string) !thermo.Fluid {
	db := components.load_default()!
	return db.fluid(.pr, cas)!
}

// Each configuration's iterations by D7's strategy, measured, which can't
// grow: inside-out's outer and inner, then Naphtali–Sandholm's.
const config_iterations = {
	'absorber':               [5, 13, 3]
	'stripper':               [4, 10, 3]
	'reboiled absorber':      [5, 22, 3]
	'refluxed stripper':      [4, 17, 3]
	'saturated':              [5, 19, 3]
	'5 K below':              [5, 19, 3]
	'to 280 K':               [5, 19, 3]
	'draws and heaters':      [3, 9, 2]
	'NRTL stripper':          [3, 10, 2]
	'NRTL reboiled absorber': [3, 12, 3]
	'NRTL refluxed stripper': [5, 15, 3]
	'NRTL partial':           [5, 23, 3]
	'NRTL partial_mixed':     [5, 25, 3]
	'acetone absorber':       [4, 14, 3]
}

// solved_checked solves a column by the strategy, which checks it (D9),
// and holds it to inside-out, then Naphtali–Sandholm, in the iterations
// recorded.
fn solved_checked(name string, col Column) !Solution {
	sol := col.solve() or { return error('${name}: ${err.msg()}') }
	want := config_iterations[name] or { panic('no iterations recorded for ${name}') }
	assert sol.method == 'inside-out, then Naphtali–Sandholm', '${name}: ${sol.fallback}'
	assert sol.outer <= want[0] && sol.inner <= want[1] && sol.iterations <= want[2], '${name}: ${sol.outer} outer, ${sol.inner} inner, ${sol.iterations} Newton'
	assert sol.checked.balance <= check_tol && sol.checked.lnf <= check_tol
	return sol
}

const methane = '74-82-8'
const ethane = '74-84-0'
const propane = '74-98-6'
const butane = '106-97-8'
const pentane = '109-66-0'
const octane = '111-65-9'

// A lean-oil absorber and a stripper on PR, with no condenser or reboiler:
// no specs. The absorber takes most of the propane and butane into the oil
// and little of the methane; the stripper's gas takes the light ends out.
fn test_absorber_and_stripper_pr() {
	fluid := pr_fluid([methane, ethane, propane, butane, octane])!
	absorber := new_column(fluid, Config{
		stages:    8
		condenser: .none
		reboiler:  .none
		feeds:     [feed_at(fluid, 'oil', 1, 300.0, 3e6, [0.0, 0.0, 0.0, 0.0, 50.0])!,
			feed_at(fluid, 'gas', 8, 300.0, 3e6, [70.0, 15.0, 10.0, 5.0, 0.0])!]
		pressure:  Pressure{
			top: 3e6
		}
	})!
	a := solved_checked('absorber', absorber)!
	gas_out := a.products.filter(it.name == 'vapour')[0].flows
	assert gas_out[0] > 0.8 * 70.0 && gas_out[3] < 0.3 * 5.0, '${gas_out}'
	stripper := new_column(fluid, Config{
		stages:    6
		condenser: .none
		reboiler:  .none
		feeds:     [
			feed_at(fluid, 'rich', 1, 390.0, 5e5, [0.5, 2.0, 5.0, 5.0, 50.0])!,
			feed_at(fluid, 'strip', 6, 390.0, 5e5, [10.0, 0.0, 0.0, 0.0, 0.0])!,
		]
		pressure:  Pressure{
			top: 5e5
		}
	})!
	s := solved_checked('stripper', stripper)!
	lean := s.products.filter(it.name == 'bottoms')[0].flows
	assert lean[2] < 0.5 * 5.0, '${lean}'
}

// A reboiled absorber (a reboiler, no condenser) and a refluxed stripper (a
// condenser, no reboiler) on PR, one spec each.
fn test_reboiled_absorber_and_refluxed_stripper_pr() {
	fluid := pr_fluid([methane, ethane, propane, butane, pentane])!
	rb := new_column(fluid, Config{
		stages:    12
		condenser: .none
		reboiler:  .partial
		feeds:     [
			feed_at(fluid, 'lean', 1, 280.0, 2e6, [0.0, 0.0, 0.0, 10.0, 30.0])!,
			feed_at(fluid, 'feed', 5, 290.0, 2e6, [20.0, 20.0, 20.0, 10.0, 0.0])!,
		]
		pressure:  Pressure{
			top: 2e6
		}
		specs:     ['bottoms.n[ethane] = 0.02*feeds.n[ethane]']
	})!
	b := solved_checked('reboiled absorber', rb)!
	assert math.abs(b.products.filter(it.name == 'bottoms')[0].flows[1] - 0.4) <= 1e-9
	rs := new_column(fluid, Config{
		stages:    10
		condenser: .total
		reboiler:  .none
		feeds:     [feed_at(fluid, 'vapour', 10, 330.0, 1.5e6, [5.0, 20.0, 40.0, 25.0, 10.0])!]
		pressure:  Pressure{
			top: 1.5e6
		}
		specs:     ['reflux_ratio = 2']
	})!
	solved_checked('refluxed stripper', rs)!
}

// Subcooled reflux: by a margin below the bubble point, and to a given T.
// The condenser takes the subcooling's sensible heat besides; the
// distillate leaves at its T.
fn test_subcooled_reflux_pr() {
	fluid := pr_fluid([ethane, propane, butane, pentane])!
	base := Config{
		stages:    20
		condenser: .total
		reboiler:  .partial
		feeds:     [feed_at(fluid, 'feed', 10, 320.0, 1.5e6, [10.0, 30.0, 50.0, 10.0])!]
		pressure:  Pressure{
			top: 1.5e6
		}
		specs:     ['reflux_ratio = 2.5', 'bottoms.F = 60 mol/s']
	}
	at := solved_checked('saturated', new_column(fluid, base)!)!
	margin := new_column(fluid, Config{
		...base
		subcool_margin: 5.0
	})!
	m := solved_checked('5 K below', margin)!
	fixed := new_column(fluid, Config{
		...base
		subcool_t: 280.0
	})!
	f := solved_checked('to 280 K', fixed)!
	d := m.products.filter(it.name == 'distillate')[0]
	assert math.abs(d.t - (m.x[margin.t_at(0)] - 5.0)) <= 1e-12
	assert f.products.filter(it.name == 'distillate')[0].t == 280.0
	// More duty for more subcooling.
	assert at.checked.condenser_duty > m.checked.condenser_duty
	assert m.checked.condenser_duty > f.checked.condenser_duty
}

// Side draws, at a rate, by a fraction and free (a liquid and a vapour),
// and heaters: a side reboiler and an intercooler. The free vapour draw is
// a large share of its stage, so a slip of 1e-8 in it shows in the check's
// balance there.
fn test_draws_and_heaters_pr() {
	fluid := pr_fluid([ethane, propane, butane, pentane])!
	col := new_column(fluid, Config{
		stages:    20
		condenser: .partial
		reboiler:  .partial
		feeds:     [feed_at(fluid, 'feed', 10, 320.0, 1.5e6, [10.0, 30.0, 50.0, 10.0])!]
		draws:     [Draw{
			name:  'side'
			stage: 5
			phase: .liquid
			rate:  3.0
		}, Draw{
			name:     'vside'
			stage:    15
			phase:    .vapour
			fraction: 0.05
		}, Draw{
			name:  'free'
			stage: 7
			phase: .liquid
		}, Draw{
			name:  'vfree'
			stage: 17
			phase: .vapour
		}]
		heaters:   [Heater{
			name:  'side reboiler'
			stage: 16
			duty:  2e5
		}, Heater{
			name:  'intercooler'
			stage: 4
			duty:  -1e5
		}]
		pressure:  Pressure{
			top:  1.5e6
			drop: 1e3
		}
		specs:     ['reflux_ratio = 3', 'bottoms.F = 50 mol/s', 'free.F = 2 mol/s', 'vfree.F = 15 mol/s']
	})!
	sol := solved_checked('draws and heaters', col)!
	for p in sol.products {
		if p.name == 'side' {
			assert math.abs(sum(p.flows) - 3.0) <= 1e-12
		}
		if p.name == 'free' {
			assert math.abs(sum(p.flows) - 2.0) <= 1e-9
		}
		if p.name == 'vfree' {
			assert math.abs(sum(p.flows) - 15.0) <= 1e-9
		}
	}
}

fn nrtl_fluid() !thermo.Fluid {
	db := components.load_default()!
	return db.gamma_phi(['methanol', 'water'], liquid: .nrtl)!.fluid
}

// The configurations on a γ–φ fluid, NRTL methanol–water at 1 atm: a
// stripper (live steam), a reboiled absorber, a refluxed stripper, and a
// partial and a mixed condenser.
fn test_configurations_nrtl() {
	fluid := nrtl_fluid()!
	p := Pressure{
		top: 101325.0
	}
	stripper := new_column(fluid, Config{
		stages:    8
		condenser: .none
		reboiler:  .none
		feeds:     [feed_at(fluid, 'feed', 1, 340.0, 101325.0, [10.0, 90.0])!,
			feed_at(fluid, 'steam', 8, 380.0, 101325.0, [0.0, 20.0])!]
		pressure:  p
	})!
	solved_checked('NRTL stripper', stripper)!
	reboiled := new_column(fluid, Config{
		stages:    10
		condenser: .none
		reboiler:  .partial
		feeds:     [feed_at(fluid, 'water', 1, 330.0, 101325.0, [0.0, 20.0])!,
			feed_at(fluid, 'feed', 4, 345.0, 101325.0, [30.0, 30.0])!]
		pressure:  p
		specs:     ['bottoms.F = 45 mol/s']
	})!
	solved_checked('NRTL reboiled absorber', reboiled)!
	refluxed := new_column(fluid, Config{
		stages:    8
		condenser: .total
		reboiler:  .none
		feeds:     [feed_at(fluid, 'vapour', 8, 360.0, 101325.0, [40.0, 60.0])!]
		pressure:  p
		specs:     ['reflux_ratio = 1.5']
	})!
	solved_checked('NRTL refluxed stripper', refluxed)!
	for cond in [Condenser.partial, .partial_mixed] {
		specs := if cond == .partial {
			['reflux_ratio = 2', 'bottoms.F = 50 mol/s']
		} else {
			['reflux_ratio = 2', 'vapour.F = 10 mol/s', 'bottoms.F = 50 mol/s']
		}
		col := new_column(fluid, Config{
			stages:    15
			condenser: cond
			reboiler:  .partial
			feeds:     [feed_at(fluid, 'feed', 8, 340.0, 101325.0, [50.0, 50.0])!]
			pressure:  p
			specs:     specs
		})!
		solved_checked('NRTL ${cond}', col)!
	}
}

// ChemSep's acetone absorber (AcetoneAbsorber_HenrysLaw.sep, one of its
// examples): 10 stages at 1 bar, water at 30 °C onto the top, air (as
// nitrogen) with 1% acetone at 80 °C into the bottom; NRTL, ChemSep's
// bank's acetone–water pair, which the case also types, and nitrogen by
// Henry's law (here IAPWS's constant, M6's D6). Solved and checked; its
// numbers against ChemSep's are step 13's.
fn test_chemsep_acetone_absorber() {
	db := components.load_default()!
	setup := db.gamma_phi(['nitrogen', 'acetone', 'water'], liquid: .nrtl, henry: ['nitrogen'])!
	fluid := setup.fluid
	col := new_column(fluid, Config{
		stages:    10
		condenser: .none
		reboiler:  .none
		feeds:     [feed_at(fluid, 'water', 1, 303.15, 1e5, [0.0, 0.0, 0.88])!,
			feed_at(fluid, 'gas', 10, 353.15, 1e5, [0.1, 0.01, 0.0])!]
		pressure:  Pressure{
			top: 1e5
		}
	})!
	sol := solved_checked('acetone absorber', col)!
	gas := sol.products.filter(it.name == 'vapour')[0].flows
	// Most of the acetone is absorbed; the water takes almost no nitrogen.
	assert gas[1] < 0.2 * 0.01 && gas[0] > 0.99 * 0.1, '${gas}'
}
