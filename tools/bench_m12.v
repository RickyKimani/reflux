// bench_m12 times reflux for M12 step 17 (criterion 12), as
// tools/gen_m12_bench.py runs it before and after DWSIM's, FeOS's and
// teqp's runs of the same:
//
//     v -prod -cc gcc -o bench_m12.exe tools/bench_m12.v
//     bench_m12.exe --build          # how it was built
//     bench_m12.exe ROUNDS           # every case, ROUNDS rounds each
//
// The cases:
// - a natural gas (nitrogen, methane, ethane, propane, n-butane: DWSIM's in
//   tools/gen_m12_dwsim.py) by PR, LKP and PC-SAFT: PT flashes at three
//   two-phase states, its dew line traced through the critical point by
//   envelope.envelope, and F with its first derivatives at one state
//   (`residual`, for teqp's fugacity coefficients);
// - water–methanol by CPA and CO₂–methanol by PSRK: PT flashes at three
//   two-phase states each, which no other program here flashes.
// A round is a case's calls, after one untimed round; it prints one JSON
// object: each case's µs per call by round, its answers (β, or the
// envelope's cricondentherm and cricondenbar, or V and F), and each gas model's
// parameters, for the Python side to build the same fluids.
module main

import components
import envelope
import flash
import json2
import os
import thermo
import time

const gas = ['nitrogen', 'methane', 'ethane', 'propane', 'n-butane']

const gas_z = [0.02, 0.85, 0.07, 0.04, 0.02]

// T K, P Pa: inside the gas's envelope on all three models
const gas_states = [[200.0, 3e6], [220.0, 4e6], [180.0, 1e6]]

// T K, P Pa, the first component's z (water's, by CPA)
const cpa_states = [[350.0, 101325.0, 0.5], [360.0, 101325.0, 0.7], [345.0, 101325.0, 0.3]]

const psrk_states = [[313.15, 5e6, 0.5], [313.15, 7e6, 0.6], [298.15, 4e6, 0.5]]

// the state of `residual`: the gas's vapour at 250 K and 5 MPa
const f_state = [250.0, 5e6]

struct Case {
	model   string
	kind    string
	us      []f64 // each round's µs per call
	answers []f64
}

struct Parameters {
	model string
	names []string
	tc    []f64 // K
	pc    []f64 // Pa
	omega []f64
	texts []string // each compound's parameters as the setup prints them
	pairs []string // "i j k" for each pair's kᵢⱼ as the file gives it
	kij   []f64    // a cubic's, nc×nc row-major
}

struct Out {
mut:
	cases      []Case
	parameters []Parameters
}

fn ms_since(t0 u64) f64 {
	return f64(time.sys_mono_now() - t0) / 1e6
}

struct Fl {
	name  string
	fluid thermo.Fluid
	z     []f64
	tpz   [][]f64 // T, P and the first z, or T and P on z
	setup components.EosSetup
}

fn feed(f Fl, s []f64) []f64 {
	return if s.len == 3 { [s[2], 1.0 - s[2]] } else { f.z }
}

// call is one of a case's calls, its answers.
fn call(f Fl, kind string, k int) ![]f64 {
	match kind {
		'pt' {
			s := f.tpz[k]
			return [flash.pt(f.fluid.model, s[0], s[1], feed(f, s))!.beta]
		}
		'envelope' {
			e := envelope.envelope(f.fluid.model, f.z)!
			ct := e.cricondentherm or { return error('no cricondentherm: ${e.ended}') }
			cb := e.cricondenbar or { return error('no cricondenbar: ${e.ended}') }
			return [ct.t, ct.p, cb.t, cb.p, f64(e.points.len)]
		}
		else {
			m := f.fluid.helmholtz()!
			st := thermo.solve_tp(m, f_state[0], f_state[1], f.z, .vapor)!
			r := m.residual(f_state[0], st.v, f.z)
			mut out := [st.v, r.f, r.f_v, r.f_t]
			out << r.f_n
			return out
		}
	}
}

fn calls(kind string) int {
	return if kind == 'pt' { 3 } else { 1 }
}

fn run(f Fl, kind string, rounds int) !Case {
	nk := calls(kind)
	mut answers := []f64{}
	for k in 0 .. nk {
		answers << call(f, kind, k)!
	}
	// residual alone is a microsecond: many calls a round
	reps := if kind == 'residual' { 1000 } else { 1 }
	m := f.fluid.helmholtz() or { thermo.Model(thermo.Cubic{}) }
	st := if kind == 'residual' {
		thermo.solve_tp(m, f_state[0], f_state[1], f.z, .vapor)!
	} else {
		thermo.State{}
	}
	mut us := []f64{}
	for _ in 0 .. rounds {
		t0 := time.sys_mono_now()
		if kind == 'residual' {
			for _ in 0 .. reps {
				_ := m.residual(f_state[0], st.v, f.z)
			}
		} else {
			for k in 0 .. nk {
				_ := call(f, kind, k)!
			}
		}
		us << ms_since(t0) * 1e3 / f64(nk * reps)
	}
	return Case{f.name, kind, us, answers}
}

fn parameters(f Fl) Parameters {
	comps := f.fluid.model.components()
	mut kij := []f64{}
	if m := f.fluid.helmholtz() {
		if m is thermo.Cubic {
			kij = m.kij.clone()
		}
	}
	return Parameters{
		model: f.name
		names: comps.map(it.name)
		tc:    comps.map(it.tc)
		pc:    comps.map(it.pc)
		omega: comps.map(it.omega)
		texts: f.setup.parameters
		pairs: f.setup.pairs.map('${it.i} ${it.j} ${it.k}')
		kij:   kij
	}
}

fn main() {
	args := os.args[1..]
	if args.len == 1 && args[0] == '--build' {
		println(json2.encode({
			'compiler': $if gcc { 'gcc' } $else { 'other' }
			'prod':     $if prod { 'yes' } $else { 'no' }
		}))
		return
	}
	rounds := if args.len > 0 { args[0].int() } else { 20 }
	db := components.load_default() or { panic(err) }
	pr := db.fluid(.pr, gas) or { panic(err) }
	lkp := db.lkp(gas) or { panic(err) }
	saft := db.pcsaft(gas) or { panic(err) }
	cpa := db.cpa(['water', 'methanol']) or { panic(err) }
	psrk := db.psrk(['carbon dioxide', 'methanol']) or { panic(err) }
	fluids := [
		Fl{'PR', pr, gas_z, gas_states, components.EosSetup{
			fluid: pr
		}},
		Fl{'LKP', lkp.fluid, gas_z, gas_states, lkp},
		Fl{'PC-SAFT', saft.fluid, gas_z, gas_states, saft},
		Fl{'CPA', cpa.fluid, []f64{}, cpa_states, cpa},
		Fl{'PSRK', psrk.fluid, []f64{}, psrk_states, psrk},
	]
	mut out := Out{}
	for f in fluids {
		kinds := if f.z.len > 0 { ['pt', 'envelope', 'residual'] } else { ['pt'] }
		for kind in kinds {
			// LKP is a PhaseModel with no F(T, V, n) (D5)
			if kind == 'residual' && f.name == 'LKP' {
				continue
			}
			n := if kind == 'envelope' { (rounds + 3) / 4 } else { rounds }
			out.cases << run(f, kind, n) or { panic('${f.name} ${kind}: ${err}') }
		}
		if f.z.len > 0 {
			out.parameters << parameters(f)
		}
	}
	println(json2.encode(out))
}
