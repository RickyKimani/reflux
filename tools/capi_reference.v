// capi_reference writes the V API's answers for a reference set of states,
// for the Python tests to compare with the C API's bit for bit (M10a, D12 and
// exit criterion 3). It calls components, thermo and flash directly, never
// capi, and computes each point as reflux.h documents: properties per mole as
// the extensive ones over Σz, a phase in the place of its label (liquid,
// vapour, liquid2 since ABI 2), the whole summed over the phases in the
// flash's order, and an answer that isn't finite as none, but an
// incompressible liquid's Cv and speed of sound, which it hasn't.
// tools/python.vsh builds it with the library's compiler and flags, runs it,
// and points the tests at what it wrote:
//
//     v -cc gcc -prod -o capi_reference tools/capi_reference.v
//     capi_reference reference.json
//
// Floats are written as the hex of their bits, so that NaN and -0 compare too.
// It's never committed: bits differ between compilers and maths libraries.
// Flowsheets, studies, optimisations and fits are held to the command line
// itself, built the same way (M10b step 10), not to a copy of it here.
module main

import components
import envelope
import flash
import math
import mixing
import numeric
import os
import strings
import thermo
import transport

// A fluid of the reference set, as the Python side builds it again.
struct FluidCase {
	equation  string
	names     []string
	alpha     string
	kij       bool
	overrides [][]string // pairs of names
	ks        []f64      // their kij
	// A γ–φ fluid's (ABI 2), whose equation is its liquid model's name.
	vapour   string // "ideal gas", or a cubic's name
	poynting bool
	henry    []string
	ideal    bool
	pairs    [][]string // each a, b, then its parameters' expressions
	// States of the case's own, each T, P and z, for two liquids or three
	// phases.
	extra [][]f64
	// A cubic's EoS/Gᴱ rule and its liquid model (M12): pairs are then the
	// liquid's, overrides Wong–Sandler's kᵢⱼ.
	mixing string
	liquid string
}

const fluids = [
	FluidCase{
		equation: 'PR'
		names:    ['methane', 'n-butane']
		alpha:    'equation'
		kij:      true
	},
	FluidCase{
		equation: 'SRK'
		names:    ['methane', 'ethane', 'n-butane']
		alpha:    'equation'
		kij:      true
	},
	FluidCase{
		equation: 'PR'
		names:    ['n-butane']
		alpha:    'mathias_copeman'
		kij:      true
	},
	// Water, n-decane and methane: three phases, and two liquids (ABI 2;
	// MORE_PHASES in ABI 1), M6's states.
	FluidCase{
		equation: 'PR'
		names:    ['water', 'n-decane', 'methane']
		alpha:    'equation'
		kij:      true
		extra:    [[350.0, 5e5, 0.5, 0.3, 0.2], [300.0, 10e5, 0.6, 0.4, 0.0]]
	},
	FluidCase{
		equation:  'PR'
		names:     ['methane', 'ethane', 'propane', 'n-butane', 'nitrogen']
		alpha:     'equation'
		kij:       true
		overrides: [['methane', 'nitrogen']]
		ks:        [0.03]
	},
	// Water by IAPWS-95 (M5a's D16): no α, no kᵢⱼ. 200 K and 150 K are below
	// its model's states, so its refusals come through too.
	FluidCase{
		equation: 'IAPWS-95'
		names:    ['water']
		alpha:    'equation'
		kij:      false
	},
	// Water by IF97 (ABI 2, M5b's D14): phases with no F(T, V, n), so no TV
	// or UV flash, and region 4's vapour pressure, none below 273.15 K.
	FluidCase{
		equation: 'IF97'
		names:    ['water']
		alpha:    'equation'
		kij:      false
	},
	// γ–φ fluids (ABI 2, M6): NRTL's ethanol and water on the ideal gas,
	// with a pair given in place of the bank's;
	FluidCase{
		equation: 'NRTL'
		names:    ['ethanol', 'water']
		alpha:    'equation'
		kij:      false
		vapour:   'ideal gas'
		poynting: true
		pairs:    [
			['water', 'ethanol', '3.4578 - 586.081 K / T', '-0.8009 + 246.18 K / T', '0.3'],
		]
	},
	// water and 1-butanol, two liquids at 300 K, PR's vapour on pr.ipd's
	// kᵢⱼ, no Poynting factor;
	FluidCase{
		equation: 'NRTL'
		names:    ['water', '1-butanol']
		alpha:    'equation'
		kij:      true
		vapour:   'PR'
		extra:    [[300.0, 101325.0, 0.8, 0.2]]
	},
	// UNIQUAC's water with methane by Henry's law (IAPWS's constant), PR's
	// vapour.
	FluidCase{
		equation: 'UNIQUAC'
		names:    ['methane', 'water']
		alpha:    'equation'
		kij:      true
		vapour:   'PR'
		poynting: true
		henry:    ['methane']
	},
	// M12's (step 14): LKP, with no F(T, V, n), so no vapour pressure, TV
	// or UV; CPA with a pair's k given; PC-SAFT; PSRK;
	FluidCase{
		equation: 'LKP'
		names:    ['methane', 'ethane', 'propane']
		alpha:    'equation'
		kij:      true
	},
	FluidCase{
		equation:  'CPA'
		names:     ['water', 'methanol', 'n-hexane']
		alpha:     'equation'
		kij:       true
		overrides: [['water', 'methanol']]
		ks:        [-0.05]
		extra:     [[298.15, 101325.0, 0.45, 0.15, 0.4]]
	},
	FluidCase{
		equation: 'PC-SAFT'
		names:    ['methane', 'n-butane']
		alpha:    'equation'
		kij:      true
	},
	FluidCase{
		equation: 'PSRK'
		names:    ['acetone', 'water']
		alpha:    'equation'
		kij:      true
	},
	// SRK with MHV2 on NRTL, a pair given; PR with Wong–Sandler on UNIQUAC,
	// its kᵢⱼ given.
	FluidCase{
		equation: 'SRK'
		names:    ['acetone', 'methanol', 'water']
		alpha:    'equation'
		mixing:   'MHV2'
		liquid:   'NRTL'
		pairs:    [['acetone', 'water', '0.5 + 300 K / T', '1.2 + 150 K / T', '0.3']]
	},
	FluidCase{
		equation:  'PR'
		names:     ['acetone', 'water']
		alpha:     'equation'
		mixing:    'WS'
		liquid:    'UNIQUAC'
		overrides: [['acetone', 'water']]
		ks:        [0.25]
	},
]

// M12's equations, by the names their setups give, and the EoS/Gᴱ rules.
const eos_models = ['LKP', 'CPA', 'PC-SAFT', 'PSRK']
const rules = {
	'HV':   mixing.Rule.hv
	'MHV1': .mhv1
	'MHV2': .mhv2
	'WS':   .ws
}

// γ–φ fluids' liquid models, by the names their setups give.
const liquids = {
	'NRTL':    components.LiquidModel.nrtl
	'UNIQUAC': .uniquac
}

const equations = {
	'PR':  thermo.CubicKind.pr
	'SRK': .srk
}

const ts = [200.0, 300.0, 450.0]
const ps = [1e5, 20e5, 80e5]

// Statuses and labels, as reflux.h numbers them.
const ok = 0
const bad_input = 1
const supercritical = 7
const not_finite = 8
const no_volume_root = 3
const no_convergence = 2
const no_value = 9

// status_of is a failure's status, as capi's flash_status gives it: a flash's
// kind, or else a bad input (an IF97 state outside its range).
fn status_of(e IError) int {
	if e is flash.FlashError {
		return int(e.kind) + 1
	}
	return bad_input
}

// place is a phase's place in a flash's layout (ABI 2).
fn place(l thermo.PhaseLabel) int {
	return match l {
		.liquid { 0 }
		.vapor { 1 }
		.liquid2 { 2 }
	}
}

fn bits(x f64) string {
	return '"0x${math.f64_bits(x).hex()}"'
}

fn bits_list(xs []f64) string {
	return '[' + xs.map(bits(it)).join(', ') + ']'
}

fn nans(n int) []f64 {
	return []f64{len: n, init: math.nan()}
}

fn all_finite(xs []f64) bool {
	return xs.all(math.is_finite(it))
}

// quote writes s as a JSON string.
fn quote(s string) string {
	mut b := strings.new_builder(s.len + 2)
	b.write_u8(`"`)
	for c in s {
		match c {
			`"` { b.write_string('\\"') }
			`\\` { b.write_string('\\\\') }
			`\n` { b.write_string('\\n') }
			`\r` { b.write_string('\\r') }
			`\t` { b.write_string('\\t') }
			else {
				if c < 0x20 {
					b.write_string('\\u00${c.hex()}')
				} else {
					b.write_u8(c)
				}
			}
		}
	}
	b.write_u8(`"`)
	return b.str()
}

// feeds are the compositions a fluid of nc compounds is tried at: one that
// adds up to 1, and three times as much of another, so that per mole means
// per mole. A total of 2 wouldn't do: dividing by a power of two is exact, so
// x/n and x·(1/n) would agree to the bit (step 7's planted mistakes).
fn feeds(nc int) [][]f64 {
	return match nc {
		1 { [[1.0], [3.0]] }
		2 { [[0.5, 0.5], [2.25, 0.75]] }
		3 { [[0.3, 0.3, 0.4], [0.9, 0.6, 1.5]] }
		else { [[0.4, 0.2, 0.15, 0.1, 0.15], [1.2, 0.3, 0.6, 0.45, 0.45]] }
	}
}

// props_point is one point of reflux_props.
fn props_point(f thermo.Fluid, root thermo.Root, t f64, p f64, z []f64) string {
	nc := z.len
	mut status := ok
	mut values := nans(11)
	mut ln_phi := nans(nc)
	mut phase := -1
	if st := f.model.phase(t, p, z, root) {
		pr := f.props(st)
		n := numeric.sum(z)
		v := [st.z, st.v / n, pr.h / n, pr.s / n, pr.g / n, pr.u / n, pr.a / n, pr.cp / n, pr.cv / n,
			pr.w, pr.mu_jt]
		// An incompressible liquid's Cv and w aren't asked to be finite.
		mut asked := v.clone()
		if math.is_inf(f.model.phase_residual(st).dp_dv, -1) {
			asked.delete(9)
			asked.delete(8)
		}
		if all_finite(asked) && all_finite(st.ln_phi) {
			values, ln_phi = v.clone(), st.ln_phi.clone()
			phase = place(f.model.phase_label(st))
		} else {
			status = not_finite
		}
	} else {
		status = no_volume_root
	}
	return '{"root": "${root}", "t": ${bits(t)}, "p": ${bits(p)}, "z": ${bits_list(z)}, "status": ${status}, "values": ${bits_list(values)}, "ln_phi": ${bits_list(ln_phi)}, "phase": ${phase}}'
}

// psat_point is one point of reflux_psat: a pure fluid's own saturation
// line (IF97's), or the equation of state's for the compound alone.
fn psat_point(f thermo.Fluid, j int, t f64) string {
	mut status, mut p := ok, math.nan()
	if t >= f.model.components()[j].tc {
		status = supercritical
	} else if f.model is thermo.Saturates {
		p = f.model.saturation_p(t) or {
			status = bad_input
			math.nan()
		}
	} else {
		m := f.helmholtz() or { panic(err) }
		// A cubic's compound alone, with its α; a pure fluid's own model; any
		// other model's compound alone (M12 step 14).
		pure := if m is thermo.Cubic {
			thermo.Model(thermo.new_cubic(m.kind, [m.comps[j]], alphas: [m.alphas[j]]) or {
				panic(err)
			})
		} else {
			thermo.pure_of(m, j) or { panic(err) }
		}
		// Where thermo's substitution fails, the envelope's Newton (M12
		// step 14).
		p = thermo.saturation_pressure(pure, t) or {
			sat := envelope.saturation_pressure(pure, t) or {
				status = no_convergence
				envelope.Saturated{
					p: math.nan()
				}
			}
			sat.p
		}
	}
	return '{"component": ${j}, "t": ${bits(t)}, "status": ${status}, "p": ${bits(p)}}'
}

fn stability_point(m thermo.PhaseModel, t f64, p f64, z []f64) string {
	st := flash.stability(m, t, p, z) or {
		return '{"t": ${bits(t)}, "p": ${bits(p)}, "z": ${bits_list(z)}, "status": ${status_of(err)}, "stable": -1, "tm": ${bits(math.nan())}, "w": ${bits_list(nans(z.len))}}'
	}
	mut best := -1
	for i, tr in st.trials {
		if !tr.trivial && (best < 0 || tr.tm < st.trials[best].tm) {
			best = i
		}
	}
	total := numeric.sum(z)
	tm, w := if best < 0 { 0.0, z.map(it / total) } else { st.trials[best].tm, st.trials[best].w }
	stable := if st.stable { 1 } else { 0 }
	return '{"t": ${bits(t)}, "p": ${bits(p)}, "z": ${bits_list(z)}, "status": ${ok}, "stable": ${stable}, "tm": ${bits(tm)}, "w": ${bits_list(w)}}'
}

// transport_point is one point of reflux_transport (M5b's D17): the phase at
// its label's volume root, the setup's transport model there, each value
// with its status, and the point's reasons, but a vapour's surface
// tension's.
fn transport_point(f thermo.Fluid, tm transport.Model, label thermo.PhaseLabel, t f64, p f64, z []f64) string {
	mut values := nans(3)
	mut statuses := [no_value, no_value, no_value]
	mut reason := ''
	root := if label == .vapor { thermo.Root.vapor } else { thermo.Root.liquid }
	if st := f.model.phase(t, p, z, root) {
		n := numeric.sum(z)
		tr := tm.phase(label, t, p, z.map(it / n), st.v / n)
		for k, r in [tr.viscosity, tr.conductivity, tr.surface_tension] {
			if r.ok() {
				values[k] = r.value
				statuses[k] = ok
			}
		}
		reason = tr.reasons(label).join('; ')
	} else {
		statuses = [no_volume_root, no_volume_root, no_volume_root]
		reason = err.msg()
	}
	return '{"label": "${label}", "t": ${bits(t)}, "p": ${bits(p)}, "z": ${bits_list(z)}, "status": ${statuses}, "values": ${bits_list(values)}, "reason": ${quote(reason)}}'
}

// FlashPoint is one point of reflux_flash, and with an answer the PT values
// the other flashes are given.
struct FlashPoint {
	json string
	ok   bool
	h    f64
	s    f64
	v    f64
	p    f64
}

fn run_flash(spec string, f thermo.Fluid, a f64, b f64, z []f64) !flash.FlashResult {
	return match spec {
		'pt' { flash.pt(f.model, a, b, z)! }
		'ph' { flash.ph(f, a, b, z)! }
		'ps' { flash.ps(f, a, b, z)! }
		'tv' { flash.tv(f.helmholtz()!, a, b, z)! }
		'uv' { flash.uv(f, a, b, z)! }
		'tvf' { flash.tvf(f.model, a, b, z)! }
		else { flash.pvf(f.model, a, b, z)! }
	}
}

fn flash_point(spec string, f thermo.Fluid, a f64, b f64, z []f64) FlashPoint {
	nc := z.len
	head := '"spec": "${spec}", "a": ${bits(a)}, "b": ${bits(b)}, "z": ${bits_list(z)}'
	failed := fn [head, nc] (status int) FlashPoint {
		return FlashPoint{
			json: '{${head}, "status": ${status}, "out": ${bits_list(nans(6))}, "liquid": ${bits_list(nans(4))}, "vapor": ${bits_list(nans(4))}, "liquid2": ${bits_list(nans(4))}, "x_liquid": ${bits_list(nans(nc))}, "x_vapor": ${bits_list(nans(nc))}, "x_liquid2": ${bits_list(nans(nc))}, "n_phases": 0}'
		}
	}
	r := run_flash(spec, f, a, b, z) or { return failed(status_of(err)) }
	// Each phase in its label's place: liquid, vapour, liquid2 (ABI 2).
	mut phase := [nans(4), nans(4), nans(4)]
	mut x := [nans(nc), nans(nc), nans(nc)]
	mut h, mut s, mut v := 0.0, 0.0, 0.0
	for ph in r.phases {
		pr := f.props(ph.state)
		h += ph.fraction * pr.h
		s += ph.fraction * pr.s
		v += ph.fraction * ph.state.v
		j := place(ph.label)
		phase[j] = [ph.fraction, ph.state.v, pr.h, pr.s]
		x[j] = ph.state.n.clone()
	}
	out := [r.beta, r.t, r.p, h, s, v]
	if !all_finite(out) {
		return failed(not_finite)
	}
	return FlashPoint{
		json: '{${head}, "status": ${ok}, "out": ${bits_list(out)}, "liquid": ${bits_list(phase[0])}, "vapor": ${bits_list(phase[1])}, "liquid2": ${bits_list(phase[2])}, "x_liquid": ${bits_list(x[0])}, "x_vapor": ${bits_list(x[1])}, "x_liquid2": ${bits_list(x[2])}, "n_phases": ${r.phases.len}}'
		ok:   true
		h:    h
		s:    s
		v:    v
		p:    r.p
	}
}

// Built is a reference fluid, as the C API holds it: the fluid, its setup's
// text and its transport model.
struct Built {
	fluid     thermo.Fluid
	text      string
	transport transport.Model
}

fn build(db components.Database, fc FluidCase) !Built {
	mut cas := []string{}
	for name in fc.names {
		cas << db.find(name)!.ids.cas
	}
	if fc.mixing != '' || fc.equation in eos_models {
		return build_m12(db, fc, cas)!
	}
	if liquid := liquids[fc.equation] {
		mut pairs := []components.PairOverride{}
		for pr in fc.pairs {
			pairs << components.PairOverride{
				a:     db.find(pr[0])!.ids.cas
				b:     db.find(pr[1])!.ids.cas
				texts: pr[2..]
			}
		}
		vapour := if fc.vapour == 'ideal gas' {
			?thermo.CubicKind(none)
		} else {
			?thermo.CubicKind(equations[fc.vapour] or { return error('no vapour ${fc.vapour}') })
		}
		s := db.gamma_phi(cas,
			liquid:   liquid
			vapour:   vapour
			kij:      fc.kij
			poynting: fc.poynting
			henry:    fc.henry
			ideal:    fc.ideal
			pairs:    pairs
		)!
		return Built{s.fluid, s.to_toml()!, components.mixture(s.records)!}
	}
	mut overrides := []components.Kij{}
	for i, pair in fc.overrides {
		overrides << components.Kij{
			cas1:    db.find(pair[0])!.ids.cas
			cas2:    db.find(pair[1])!.ids.cas
			k:       fc.ks[i]
			comment: 'set by the caller'
		}
	}
	alpha := if fc.alpha == 'mathias_copeman' {
		components.AlphaChoice.mathias_copeman
	} else {
		components.AlphaChoice.equation
	}
	s := match fc.equation {
		'IAPWS-95' {
			db.iapws95(fc.names[0])!
		}
		'IF97' {
			db.if97(fc.names[0])!
		}
		else {
			db.setup(equations[fc.equation] or { thermo.CubicKind.pr }, cas,
				alpha:     alpha
				kij:       fc.kij
				overrides: overrides
			)!
		}
	}
	return Built{s.fluid, s.to_toml()!, s.transport()!}
}

// build_m12 is an M12 case's fluid, as reflux_fluid_new and
// reflux_fluid_ge_cubic build it.
fn build_m12(db components.Database, fc FluidCase, cas []string) !Built {
	mut pairs := []components.EosPair{}
	for i, pair in fc.overrides {
		pairs << components.EosPair{
			a: db.find(pair[0])!.ids.cas
			b: db.find(pair[1])!.ids.cas
			k: fc.ks[i].str()
		}
	}
	s := if fc.mixing != '' {
		mut liquid_pairs := []components.PairOverride{}
		for pr in fc.pairs {
			liquid_pairs << components.PairOverride{
				a:     db.find(pr[0])!.ids.cas
				b:     db.find(pr[1])!.ids.cas
				texts: pr[2..]
			}
		}
		db.ge_cubic(equations[fc.equation] or { return error('no cubic ${fc.equation}') },
			rules[fc.mixing] or { return error('no rule ${fc.mixing}') }, cas,
			liquid: liquids[fc.liquid] or { return error('no liquid ${fc.liquid}') }
			pairs:  liquid_pairs
			ws:     pairs
		)!
	} else {
		match fc.equation {
			'LKP' { db.lkp(cas, pairs: pairs)! }
			'CPA' { db.cpa(cas, pairs: pairs)! }
			'PC-SAFT' { db.pcsaft(cas, pairs: pairs)! }
			else { db.psrk(cas)! }
		}
	}
	return Built{s.fluid, s.to_toml()!, components.mixture(s.records)!}
}

// has_helmholtz is whether a fluid has F(T, V, n), which TV and UV need.
fn has_helmholtz(f thermo.Fluid) bool {
	_ := f.helmholtz() or { return false }
	return true
}

fn fluid_json(db components.Database, fc FluidCase) !string {
	b := build(db, fc)!
	f := b.fluid
	nc := fc.names.len
	mut props := []string{}
	mut stab := []string{}
	mut flashes := []string{}
	for root in [thermo.Root.liquid, .vapor, .stable] {
		for z in feeds(nc) {
			for t in ts {
				for p in ps {
					props << props_point(f, root, t, p, z)
				}
			}
		}
		// Beyond the model: no finite answer, and no volume root.
		props << props_point(f, root, 1e10, 1e5, feeds(nc)[0])
		props << props_point(f, root, 300.0, 1e-300, feeds(nc)[0])
	}
	// A γ–φ fluid's compounds have no vapour pressure of the fluid's to
	// give: reflux_psat refuses the call, which the Python tests hold.
	// Nor has LKP, which has no F(T, V, n) and no line of its own.
	mut psat := []string{}
	gamma_phi := fc.equation in liquids
	for j in 0 .. nc {
		if gamma_phi || (!has_helmholtz(f) && f.model !is thermo.Saturates) {
			break
		}
		for t in [150.0, 250.0, 350.0, 450.0] {
			psat << psat_point(f, j, t)
		}
	}
	// TV and UV need F(T, V, n), which IF97 and a γ–φ fluid haven't.
	helmholtz := has_helmholtz(f)
	z := feeds(nc)[0]
	for t in ts {
		for p in ps {
			stab << stability_point(f.model, t, p, z)
			pt := flash_point('pt', f, t, p, z)
			flashes << pt.json
			if pt.ok {
				flashes << flash_point('ph', f, p, pt.h, z).json
				flashes << flash_point('ps', f, p, pt.s, z).json
				if helmholtz {
					flashes << flash_point('tv', f, t, pt.v, z).json
					flashes << flash_point('uv', f, pt.h - pt.p * pt.v, pt.v, z).json
				}
			}
		}
	}
	for beta in [0.0, 0.5, 1.0] {
		for t in [250.0, 300.0] {
			flashes << flash_point('tvf', f, t, beta, z).json
		}
		for p in [5e5, 20e5] {
			flashes << flash_point('pvf', f, p, beta, z).json
		}
	}
	flashes << flash_point('pt', f, 300.0, 1e-300, z).json
	// A case's own states, where its phases are two liquids or three (ABI
	// 2), each flash from its PT answer.
	for e in fc.extra {
		t, p, zz := e[0], e[1], e[2..]
		pt := flash_point('pt', f, t, p, zz)
		flashes << pt.json
		if pt.ok {
			flashes << flash_point('ph', f, p, pt.h, zz).json
			flashes << flash_point('ps', f, p, pt.s, zz).json
			if helmholtz {
				flashes << flash_point('tv', f, t, pt.v, zz).json
				flashes << flash_point('uv', f, pt.h - pt.p * pt.v, pt.v, zz).json
			}
		}
	}
	tm := b.transport
	mut moved := []string{}
	for label in [thermo.PhaseLabel.liquid, .vapor, .liquid2] {
		for zz in feeds(nc) {
			for t in ts {
				for p in ps {
					moved << transport_point(f, tm, label, t, p, zz)
				}
			}
		}
		// Beyond every method's range, and no volume root.
		moved << transport_point(f, tm, label, 1e10, 1e5, feeds(nc)[0])
		moved << transport_point(f, tm, label, 300.0, 1e-300, feeds(nc)[0])
	}
	mut fields := []string{}
	fields << '"equation": ${quote(fc.equation)}'
	fields << '"names": [${fc.names.map(quote(it)).join(', ')}]'
	fields << '"alpha": ${quote(fc.alpha)}'
	fields << '"kij": ${fc.kij}'
	fields << '"overrides": [${fc.overrides.map('[${quote(it[0])}, ${quote(it[1])}]').join(', ')}]'
	fields << '"ks": ${bits_list(fc.ks)}'
	fields << '"vapour": ${quote(fc.vapour)}'
	fields << '"poynting": ${fc.poynting}'
	fields << '"henry": [${fc.henry.map(quote(it)).join(', ')}]'
	fields << '"ideal": ${fc.ideal}'
	fields << '"pairs": [${fc.pairs.map('[' + it.map(quote(it)).join(', ') + ']').join(', ')}]'
	fields << '"mixing": ${quote(fc.mixing)}'
	fields << '"liquid": ${quote(fc.liquid)}'
	fields << '"setup": ${quote(b.text)}'
	fields << '"props": [\n    ${props.join(',\n    ')}]'
	fields << '"psat": [\n    ${psat.join(',\n    ')}]'
	fields << '"stability": [\n    ${stab.join(',\n    ')}]'
	fields << '"flash": [\n    ${flashes.join(',\n    ')}]'
	fields << '"transport": [\n    ${moved.join(',\n    ')}]'
	return '{\n  ${fields.join(',\n  ')}\n}'
}

// The exit script's diagrams (python/examples/phase_diagrams.py), on its
// grids: a T–x–y of methane and n-butane at 20 bar, methane's mole fraction
// i/100, and a natural gas's PT flash at T = 150 + 2.5i K and P = 1.5j bar. Each
// value is exact in binary, or a quotient both sides round alike, so NumPy and
// V build the same states.
const txy_names = ['methane', 'n-butane']
const txy_p = 20e5
const txy_steps = 100
const gas_names = ['methane', 'ethane', 'propane', 'n-butane', 'n-pentane']
const gas_z = [0.8, 0.1, 0.05, 0.03, 0.02]
const map_ts = 81
const map_ps = 80

fn examples_json(db components.Database) !string {
	binary := db.setup(.pr, txy_names)!.fluid
	mut bubble := []string{}
	mut dew := []string{}
	for i in 0 .. txy_steps + 1 {
		x := f64(i) / f64(txy_steps)
		bubble << flash_point('pvf', binary, txy_p, 0.0, [x, 1.0 - x]).json
		dew << flash_point('pvf', binary, txy_p, 1.0, [x, 1.0 - x]).json
	}
	gas := db.setup(.pr, gas_names)!.fluid
	mut grid := []string{}
	for j in 1 .. map_ps + 1 {
		for i in 0 .. map_ts {
			grid << flash_point('pt', gas, 150.0 + 2.5 * f64(i), 1.5e5 * f64(j), gas_z).json
		}
	}
	return '{"bubble": [\n  ${bubble.join(',\n  ')}],\n "dew": [\n  ${dew.join(',\n  ')}],\n "map": [\n  ${grid.join(',\n  ')}]}'
}

// M12's exit script (python/examples/envelopes.py): the natural gas's dew
// and bubble line by PR, LKP and PC-SAFT, from 1 bar; its critical points by
// PR and PC-SAFT; acetone and methanol's T–x–y at 1 atm and water and
// acetone's P–x–y at 330 K on SRK with MHV2 and NRTL; and water, methanol
// and n-hexane's PT flash at 298.15 K and 1 atm by CPA, over feeds of
// i, j and 10 − i − j mol, every one exact.
fn m12_json(db components.Database) !string {
	gas := gas_names.map(db.find(it)!.ids.cas)
	mut lines := []string{}
	mut criticals := []string{}
	for name in ['PR', 'LKP', 'PC-SAFT'] {
		m := match name {
			'PR' { db.setup(.pr, gas)!.fluid }
			'LKP' { db.lkp(gas)!.fluid }
			else { db.pcsaft(gas)!.fluid }
		}
		e := envelope.envelope(m.model, gas_z)!
		pts := e.line_points([]int{len: gas.len, init: index}, gas.len)
		mut liquid := []f64{}
		mut vapour := []f64{}
		for p in pts {
			liquid << p.liquid
			vapour << p.vapour
		}
		mut cs := []f64{}
		for c in e.crossings() {
			cs << c.t
			cs << c.p
		}
		lines << '${quote(name)}: {"t": ${bits_list(pts.map(it.t))}, "p": ${bits_list(pts.map(it.p))}, "liquid": ${bits_list(liquid)}, "vapour": ${bits_list(vapour)}, "metastable": [${pts.map(it.metastable.str()).join(', ')}], "criticals": ${bits_list(cs)}, "ended": ${quote(e.ended)}, "complete": ${e.complete}}'
		if h := m.helmholtz() {
			cps := envelope.critical_points_of(envelope.critical_points(h, gas_z)!)
			criticals << '${quote(name)}: [${cps.map('{"t": ${bits(it.t)}, "p": ${bits(it.p)}, "v": ${bits(it.v)}, "stable": ${it.stable}}').join(', ')}]'
		}
	}
	amw := ['acetone', 'methanol', 'water'].map(db.find(it)!.ids.cas)
	mhv2 := db.ge_cubic(.srk, .mhv2, amw)!
	names := mhv2.records.map(it.name)
	mut diagrams := []string{}
	for d in [
		Diagram{0, 1, 'txy', 101325.0},
		Diagram{2, 0, 'pxy', 330.0},
	] {
		b := envelope.binary_of(mhv2.fluid.model, d.a, d.b)!
		bd := if d.kind == 'pxy' { envelope.pxy(b, d.at)! } else { envelope.txy(b, d.at)! }
		mut branches := []string{}
		for br in bd.branches_of([names[d.a], names[d.b]]) {
			branches << '{"from": ${quote(br.from)}, "x": ${bits_list(br.points.map(it.x))}, "y": ${bits_list(br.points.map(it.y))}, "t": ${bits_list(br.points.map(it.t))}, "p": ${bits_list(br.points.map(it.p))}, "end": ${quote(br.end)}}'
		}
		az := bd.azeotropes_of().map('{"x": ${bits(it.x)}, "t": ${bits(it.t)}, "p": ${bits(it.p)}, "minimum_boiling": ${it.minimum_boiling}}')
		diagrams << '{"a": ${d.a}, "b": ${d.b}, "kind": ${quote(d.kind)}, "at": ${bits(d.at)}, "branches": [${branches.join(', ')}], "azeotropes": [${az.join(', ')}]}'
	}
	cpa := db.cpa(['water', 'methanol', 'n-hexane'].map(db.find(it)!.ids.cas))!.fluid
	mut lle := []string{}
	for i in 1 .. 10 {
		for j in 0 .. 11 - i {
			lle << flash_point('pt', cpa, 298.15, 101325.0, [f64(i), f64(j), f64(10 - i - j)]).json
		}
	}
	return '{"envelopes": {${lines.join(',\n  ')}},\n "critical_points": {${criticals.join(', ')}},\n "diagrams": [${diagrams.join(',\n  ')}],\n "lle": [\n  ${lle.join(',\n  ')}]}'
}

// Diagram is one of the exit script's binary diagrams: compounds a and b of
// acetone, methanol and water, at a T (pxy) or P (txy).
struct Diagram {
	a    int
	b    int
	kind string
	at   f64
}

fn main() {
	if os.args.len != 2 {
		eprintln('usage: capi_reference <file to write>')
		exit(2)
	}
	db := components.load_default() or {
		eprintln(err.msg())
		exit(1)
	}
	mut parts := []string{}
	for fc in fluids {
		parts << fluid_json(db, fc) or {
			eprintln('${fc.names}: ${err.msg()}')
			exit(1)
		}
	}
	mut compounds := []string{}
	for name in ['methane', 'water', 'n-butane'] {
		rec := db.find(name) or { panic(err) }
		compounds << '${quote(name)}: ${quote(components.write_toml(rec) or { panic(err) })}'
	}
	examples := examples_json(db) or {
		eprintln('the exit script: ${err.msg()}')
		exit(1)
	}
	m12 := m12_json(db) or {
		eprintln("M12's exit script: ${err.msg()}")
		exit(1)
	}
	how := $if prod { 'prod' } $else { 'debug' }
	text := '{"built": ${quote(how)}, "fluids": [\n${parts.join(',\n')}\n], "compounds": {${compounds.join(', ')}},\n"examples": ${examples},\n"m12": ${m12}}\n'
	os.write_file(os.args[1], text) or {
		eprintln(err.msg())
		exit(1)
	}
}
