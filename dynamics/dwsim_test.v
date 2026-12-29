module dynamics

import flash
import flowsheet
import json2
import math
import os
import quantity
import reactors
import thermo

// DWSIM 9's vessel run through time (tools/gen_m13_dwsim.py), and each reason it isn't
// reflux's (M13's step 15). DWSIM steps by a fixed time, by Euler's method; it keeps its
// vessel's enthalpy where a vessel keeps its energy; and its valve's gas follows an
// older formula. `Euler` steps as it does, on reflux's own flash, and each of the three
// can be put right in turn.

struct Euler {
	fl      thermo.Fluid
	dt      f64
	volume  f64
	kv      f64 // m³/h, by DWSIM's formula
	opening f64
	feed    []f64 // mol/s
	feed_h  f64   // J/s
	p2      f64
	// The two that aren't the step: the energy kept, rather than the enthalpy, and the
	// valve's flow by IEC 60534-2-1, with its size, m³/s.
	energy bool
	iec    f64
}

struct Row {
	t     f64
	p     f64
	total f64
	gas   f64 // mol/s
}

// normal_density is a gas's at 0 °C and 1 atm, kg/m³, as DWSIM's valves take it.
fn normal_density(fl thermo.Fluid, y []f64) !f64 {
	r := flash.pt(fl.model, 273.15, 101325.0, y)!
	for ph in r.phases {
		if ph.label == .vapor {
			// DWSIM's takes the whole composition as vapour, condensed or not.
			if r.phases.len == 1 {
				return mass_of(fl, y) / ph.state.v
			}
		}
	}
	return error('some of it condenses at 0 °C')
}

fn mass_of(fl thermo.Fluid, y []f64) f64 {
	mut m := 0.0
	for i, c in fl.model.components() {
		m += y[i] * c.mw
	}
	return m
}

// flow is the gas its valve passes, mol/s, from what the vessel is.
fn (e Euler) flow(r flash.FlashResult, y []f64) !f64 {
	mw := mass_of(e.fl, y)
	if e.iec > 0.0 {
		in_ := entry(flowsheet.Stream{
			flows:  y
			t:      r.t
			p:      r.p
			result: r
		}, flash.Tangents{}, e.fl, 0)
		got := in_.through(Setting{ k: e.opening * e.iec / 10.0, p2: e.p2, xt: 0.7, fl: 0.9 }, e.fl, 0.0,
			0)!
		return got.w / mw
	}
	rho := normal_density(e.fl, y)!
	p1, p2 := r.p / 1e5, e.p2 / 1e5
	per_hour := if p2 > p1 / 2.0 {
		519.0 * math.sqrt(rho * (p1 - p2) * p2 / r.t)
	} else {
		259.5 * p1 * math.sqrt(rho / r.t)
	}
	return e.kv * e.opening * per_hour / 3600.0 / mw
}

// run steps from what a vessel holds. A row is the vessel at the end of each step, with
// the flow that takes; the first is its start, as DWSIM's first step is.
fn (e Euler) run(t0 f64, p0 f64, n0 []f64, count int) ![]Row {
	mut n := n0.clone()
	mut total := added(n)
	mut y := n.map(it / total)
	mut r := flash.pt(e.fl.model, t0, p0, y)!
	mut out := []Row{}
	for k in 0 .. count {
		if k > 0 {
			was := out.last()
			// What comes in is mixed in first, and what leaves is of that.
			mut kept := total * enthalpy(e.fl, r) + e.dt * e.feed_h
			for i in 0 .. n.len {
				n[i] += e.dt * e.feed[i]
			}
			total = added(n)
			left := total - e.dt * was.gas
			kept *= left / total
			if e.energy {
				kept -= r.p * e.volume
			}
			for i in 0 .. n.len {
				n[i] *= left / total
			}
			total = left
			y = n.map(it / total)
			if e.energy {
				r = flash.uv(e.fl, kept / total, e.volume / total, y)!
			} else {
				// Its T is of that enthalpy at the pressure it had, and its P then of
				// that T.
				r = flash.ph(e.fl, r.p, kept / total, y)!
				m := e.fl.helmholtz() or { return error('no F') }
				r = flash.tv(m, r.t, e.volume / total, y)!
			}
		}
		out << Row{r.t, r.p, total, e.flow(r, y)!}
	}
	return out
}

fn added(x []f64) f64 {
	mut s := 0.0
	for v in x {
		s += v
	}
	return s
}

fn enthalpy(fl thermo.Fluid, r flash.FlashResult) f64 {
	mut h := 0.0
	for ph in r.phases {
		h += ph.fraction * fl.props(ph.state).h
	}
	return h
}

struct Case {
	run  json2.Any
	rows []json2.Any
}

fn dwsims(name string) ![]Case {
	all := json2.decode[json2.Any](os.read_file('${@VMODROOT}/testdata/m13_dwsim.json')!)!
	mut out := []Case{}
	for r in all.as_map()['runs']!.as_array() {
		if r.as_map()['case']!.str() == name {
			out << Case{r, r.as_map()['rows']!.as_array()}
		}
	}
	return out
}

fn num(x json2.Any, path string) f64 {
	mut v := x
	for key in path.split('.') {
		v = if key[0].is_digit() {
			v.as_array()[key.int()]
		} else {
			v.as_map()[key] or { panic(path) }
		}
	}
	return v.f64()
}

fn gas_case() !(flowsheet.Loaded, Result, Euler) {
	l := flowsheet.load('${@VMODROOT}/testdata/m13_dynamic/dwsim.toml', makers: reactors.makers())!
	r := run(l, l.dynamics[0])!
	sol := r.start or { panic('it starts steady') }
	fed := sol.streams['feed']
	return l, r, Euler{
		fl:      l.fluid
		volume:  2.0
		opening: 0.3
		feed:    fed.flows
		feed_h:  fed.total() * fed.h
		p2:      4e5
	}
}

// DWSIM's run is its own stepping on reflux's thermodynamics, to what its R of 8.314
// makes of them: 5.6e-5 more in the vessel, and 2.8e-5 more through its valve, by the
// root of its density.
fn test_dwsims_vessel_of_gas_is_its_stepping() {
	_, r, as_it_does := gas_case()!
	v := r.vessels[0]
	all := dwsims('gas')!
	assert all.len == 2
	for c in all {
		start := num(c.run, 'start.held.n')
		assert math.abs(num(c.run, 'start.held.T') - v.t[0]) <= 5e-4
		assert math.abs(start / v.amount[0] * 8.314 / quantity.molar_gas_constant - 1.0) <= 2e-6
		mine := Euler{
			...as_it_does
			dt: num(c.run, 'step')
			kv: num(c.run, 'Kv')
		}.run(v.t[0], v.p[0], v.n[0], c.rows.len)!
		mut worst := [0.0, 0.0, 0.0]
		for k, row in c.rows {
			worst[0] = math.max(worst[0], math.abs(num(row, 'held.T') - mine[k].t))
			worst[1] = math.max(worst[1], math.abs(num(row, 'held.P') / mine[k].p - 1.0))
			worst[2] = math.max(worst[2], math.abs(num(row, 'gas.n') / mine[k].gas - 1.0))
		}
		println('steps of ${num(c.run, 'step')} s: T within ${worst[0]:.1e} K, P ${worst[1]:.1e}, flow ${worst[2]:.1e}')
		assert c.rows.len == mine.len && c.rows.len >= 36
		assert worst[0] <= 3e-4 && worst[1] <= 4e-5 && worst[2] <= 4e-5
	}
}

// What's between DWSIM's end and reflux's, one reason at a time: its step, its keeping of
// H for U, and its valve's formula. With all three put right its stepping goes to
// reflux's answer.
fn test_why_dwsims_vessel_of_gas_is_not_refluxs() {
	_, r, as_it_does := gas_case()!
	v := r.vessels[0]
	c := dwsims('gas')![0]
	kv := num(c.run, 'Kv')
	end := 175.0 // s, DWSIM's last row at its steps of 5 s
	k := r.times.index(end)
	assert k > 0
	// at_end is where it gets to with ever smaller steps, by Richardson's rule on an
	// error in proportion to the step, and how much that moved.
	at_end := fn [v, end] (e Euler) !(Row, f64) {
		mut rows := []Row{}
		for dt in [5.0, 2.5, 1.25] {
			rows << Euler{
				...e
				dt: dt
			}.run(v.t[0], v.p[0], v.n[0], int(end / dt) + 1)!.last()
		}
		finer := fn (a Row, b Row) Row {
			return Row{2.0 * b.t - a.t, 2.0 * b.p - a.p, 2.0 * b.total - a.total, 2.0 * b.gas - a.gas}
		}
		once, twice := finer(rows[0], rows[1]), finer(rows[1], rows[2])
		best := Row{(4.0 * twice.t - once.t) / 3.0, (4.0 * twice.p - once.p) / 3.0, (4.0 * twice.total - once.total) / 3.0, (4.0 * twice.gas - once.gas) / 3.0}
		return best, math.abs(best.t - twice.t)
	}
	its := Euler{
		...as_it_does
		kv: kv
	}
	steps, _ := at_end(its)!
	energy, _ := at_end(Euler{ ...its, energy: true })!
	right, moved := at_end(Euler{ ...its, energy: true, iec: r.valves[0].kv })!
	theirs := c.rows.last()
	t0, p0 := num(theirs, 'held.T'), num(theirs, 'held.P')
	println('DWSIM ${t0:.3f} K, ${p0 / 1e5:.4f} bar; with no step ${steps.t:.3f}, ${steps.p / 1e5:.4f}; keeping U ${energy.t:.3f}, ${energy.p / 1e5:.4f}; the valve by IEC ${right.t:.4f}, ${right.p / 1e5:.5f} (moved ${moved:.1e} K); reflux ${v.t[k]:.4f}, ${v.p[k] / 1e5:.5f}')
	// Its step is worth 12 mK and 25 mbar, its keeping of H 4.9 K, for the work the
	// feed does on what's there, and its valve 34 mK and 9 mbar.
	assert math.abs(steps.t - t0 - 0.012) <= 1e-3 && math.abs(p0 - steps.p - 2520.0) <= 20.0
	assert math.abs(energy.t - steps.t - 4.887) <= 2e-3
	assert math.abs(energy.t - right.t - 0.034) <= 1e-3 && math.abs(energy.p - right.p - 870.0) <= 20.0
	assert math.abs(right.t - v.t[k]) <= 2e-4
	assert math.abs(right.p / v.p[k] - 1.0) <= 2e-6
}

// With a liquid in it, DWSIM's vessel isn't the size it's given: its flash at a volume
// reads the liquid's share of the amount where it wants its composition. What fills
// 0.5 m3 at 10 bar, by its own densities and reflux's, it puts at 8.86, where those
// densities make it 0.59.
fn test_dwsims_vessel_with_a_liquid_does_not_fill_its_volume() {
	c := dwsims('separator')![0]
	assert num(c.run, 'volume') == 0.5
	assert math.abs(num(c.run, 'start.held.V') - 0.5) <= 1e-5
	assert num(c.run, 'start.held.P') == 1e6
	first := c.rows[0]
	assert math.abs(num(first, 'held.n') / num(c.run, 'start.held.n') - 1.0) <= 1e-14
	assert math.abs(num(first, 'held.P') / 8.856e5 - 1.0) <= 1e-3
	for row in c.rows {
		assert num(row, 'held.V') >= 0.59
	}
}
