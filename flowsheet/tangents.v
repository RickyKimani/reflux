module flowsheet

import flash
import math
import numeric
import thermo

// Each unit's exact derivatives (M13's D5 to D8). What moves, a recycle's
// tears or an input a study varies, is m columns; each stream carries how it
// moves with every one of them, its tangent, and a unit turns its inlets'
// tangents and its own inputs' into its outlets'. That's the chain rule taken
// forwards, one unit at a time, and nothing here solves anything again: a unit
// is differentiated at the answer it has.

// Tangent is how a stream moves (D6): each component's flow, its pressure
// and its total enthalpy F·h, a column for each of m things. By F·h mixing
// and splitting are linear, and an empty stream has one too.
pub struct Tangent {
pub mut:
	n []f64 // nc rows of m
	p []f64
	h []f64 // W
}

// still is the tangent of a stream that doesn't move.
pub fn still(nc int, m int) Tangent {
	return Tangent{
		n: []f64{len: nc * m}
		p: []f64{len: m}
		h: []f64{len: m}
	}
}

// flow is how its total flow moves.
pub fn (t Tangent) flow() []f64 {
	m := t.p.len
	mut out := []f64{len: m}
	for q, x in t.n {
		out[q % m] += x
	}
	return out
}

// moves is whether it moves with column j.
fn (t Tangent) moves(j int) bool {
	m := t.p.len
	for q := j; q < t.n.len; q += m {
		if t.n[q] != 0.0 {
			return true
		}
	}
	return t.p[j] != 0.0 || t.h[j] != 0.0
}

// Moving is what a unit's derivatives are asked for: the unit as it was
// calculated, and how its inlets and its own inputs move.
pub struct Moving {
pub:
	fl       thermo.Fluid
	inlets   []Stream
	tangents []Tangent // the inlets'
	outcome  Outcome   // the unit's, on those inlets
	m        int
	// inputs are the unit's own that move, each a row of m in SI, by its key
	// in the unit's table. A component's is by its place, fractions[0].
	inputs map[string][]f64
	// The recycle the unit is in, if it's in one, has its tears' variables as
	// columns, this many from loop on. What moves from outside comes before, and
	// its specs' values after. With none, they're all alike.
	loop  int
	tears int
	// edges asks where a derivative is one side's alone (D7), which can cost
	// a stability test. A sensitivity wants to say so; a Newton step needn't.
	edges bool
	// once asks for a unit's differences by two of it a column and not four, with no
	// estimate of their error: a run through time's steps are judged by their own.
	once bool
}

// input is one of the unit's inputs' rows, or nothing moving.
pub fn (at Moving) input(key string) []f64 {
	return at.inputs[key] or { []f64{len: at.m} }
}

// edge is why a flash's derivatives are one side's, if it's asked.
pub fn (at Moving) edge(r flash.FlashResult, what string) []string {
	if !at.edges {
		return []
	}
	why := r.edge(at.fl.model) or { return ["whether ${what} is at a phase's edge couldn't be told: ${err.msg()}"] }
	return if why == '' { []string{} } else { ['${what} is at an edge: ${why}'] }
}

// UnitTangents is how a unit's outlets and energy streams move.
pub struct UnitTangents {
pub mut:
	outlets []Tangent // in the order of the outcome's
	energy  [][]f64   // a row for each of the outcome's energy streams, W
	// notes are where a derivative is one side's alone (D7), and tied the
	// inlets that set its pressure between them, all at the lowest, if there's
	// more than one: which of them does, once they move apart, is a choice.
	notes []string
	tied  []int
	// differenced names what came from differences, 'the unit' or an input's
	// key, and errors and energy_errors are those derivatives' estimates, in
	// the shape of outlets and energy. All are empty where all of it is exact.
	differenced   []string
	errors        []Tangent
	energy_errors [][]f64
}

// Differentiable is a unit with its own exact derivatives (D5), beside
// calculate. One without it is differenced alone.
pub interface Differentiable {
	// tangents is how its outlets and energy streams move.
	tangents(at Moving) !UnitTangents
	// exact_inputs are the keys of its table that tangents takes, without a
	// component's name or a place in a list. Any other is differenced (D8).
	exact_inputs() []string
}

// NotExact is a unit with no exact derivatives at one answer, though it has
// them at others, with why: it's differenced there instead.
pub struct NotExact {
	Error
pub:
	reason string
}

// msg is the reason.
pub fn (e NotExact) msg() string {
	return e.reason
}

// no_derivative is a unit's derivatives failing.
fn no_derivative(unit string, err IError) IError {
	return FlowsheetError{
		kind:   .flash_failed
		unit:   unit
		reason: 'its derivatives: ${err.msg()}'
	}
}

// state_tangents is how a stream's T, phases and volume move, as its tangent
// moves its flows, P and enthalpy. It keeps the phases it has (D7): a drum's
// liquid stays a liquid, at its bubble point though it is.
pub fn state_tangents(fl thermo.Fluid, s Stream, t Tangent) !flash.Tangents {
	return s.result.tangents(fl, s.total(), [flash.Held.p, .h]!, flash.Moves{t.n, t.p, t.h})!
}

// Blended is inlets' tangents added together, at the unit's pressure.
pub struct Blended {
pub:
	t     Tangent
	notes []string
	tied  []int
}

// blended adds up a unit's inlets as blend does, at the outlet pressure it's
// given, which moves by own, or at the lowest inlet's. Two inlets tied for the
// lowest are an edge: raised, one gives way to the other, so the pressure is
// that of the one that moves least, first of all with the recycle it's in. A
// loop with no pressure drop takes its feed's pressure, though its own would
// close it at any below that.
pub fn (at Moving) blended(given f64, own []f64) Blended {
	nc, m := at.outcome.outlets[0].flows.len, at.m
	mut t := still(nc, m)
	mut notes := []string{}
	mut tied := []int{}
	mut lowest, mut which := math.inf(1), -1
	for k, s in at.inlets {
		g := at.tangents[k]
		for q, x in g.n {
			t.n[q] += x
		}
		for j, x in g.h {
			t.h[j] += x
		}
		if s.total() == 0.0 {
			continue
		}
		level := which >= 0 && math.abs(s.p - lowest) <= 1e-12 * lowest
		if !level && s.p < lowest {
			lowest, which, tied = s.p, k, [k]
		} else if level {
			tied << k
			if at.gives_way(at.tangents[which].p, g.p) {
				lowest, which = s.p, k
			}
		}
	}
	for k, s in at.inlets {
		if s.total() == 0.0 && s.p < lowest && given == 0.0
			&& at.tangents[k].flow().any(it != 0.0) {
			notes << 'an empty inlet, at ${s.p / 1e5:.4g} bar, would set the pressure once it flows'
		}
	}
	t.p = if given > 0.0 { own.clone() } else { at.tangents[which].p.clone() }
	return Blended{t, notes, if given == 0.0 && tied.len > 1 { tied } else { []int{} }}
}

// gives_way is whether, of two tied pressures, the second moves less: with the
// recycle's own tears, or, as much, with everything.
fn (at Moving) gives_way(a []f64, b []f64) bool {
	own := at.loop + at.tears
	x, y := answers(a[at.loop..own]), answers(b[at.loop..own])
	return y < x || (y == x && answers(b) < answers(a))
}

// answers is how much a pressure answers to these columns.
fn answers(p []f64) f64 {
	mut out := 0.0
	for x in p {
		out += math.abs(x)
	}
	return out
}

// exact_inputs is its outlet pressure.
pub fn (m Mixer) exact_inputs() []string {
	return ['P']
}

// tangents adds the inlets', at the outlet's pressure.
pub fn (m Mixer) tangents(at Moving) !UnitTangents {
	b := at.blended(m.outlet_p, at.input('P'))
	return UnitTangents{
		outlets: [b.t]
		notes:   b.notes
		tied:    b.tied
	}
}

// exact_inputs are its fractions, or an outlet's flow.
pub fn (s Splitter) exact_inputs() []string {
	return ['fractions', 'flows']
}

// tangents shares the inlet's. Fractions are taken over their sum, as the
// splitter takes them, so that one of them can move alone.
pub fn (s Splitter) tangents(at Moving) !UnitTangents {
	inlet, g := at.inlets[0], at.tangents[0]
	nc, m := inlet.flows.len, at.m
	total := inlet.total()
	mut f := s.fractions.clone()
	mut df := [][]f64{len: f.len, init: []f64{len: m}}
	if s.by_flow >= 0 {
		mut own := []f64{len: m}
		for key, row in at.inputs {
			if key.starts_with('flows') {
				own = row.clone()
			}
		}
		first, rest := s.by_flow, 1 - s.by_flow
		f[first] = if total > 0.0 { s.flow / total } else { 0.0 }
		f[rest] = 1.0 - f[first]
		if total > 0.0 {
			for j, x in g.flow() {
				df[first][j] = (own[j] - f[first] * x) / total
				df[rest][j] = -df[first][j]
			}
		}
	} else {
		mut sum := []f64{len: m}
		for k in 0 .. f.len {
			df[k] = at.input('fractions[${k}]')
			for j in 0 .. m {
				sum[j] += df[k][j]
			}
		}
		for k in 0 .. f.len {
			for j in 0 .. m {
				df[k][j] -= f[k] * sum[j]
			}
		}
	}
	mut outlets := []Tangent{cap: f.len}
	for k in 0 .. f.len {
		mut t := still(nc, m)
		for j in 0 .. m {
			for i in 0 .. nc {
				t.n[i * m + j] = f[k] * g.n[i * m + j] + df[k][j] * inlet.flows[i]
			}
			t.h[j] = f[k] * g.h[j] + df[k][j] * total * inlet.h
		}
		t.p = g.p.clone()
		outlets << t
	}
	return UnitTangents{
		outlets: outlets
	}
}

// outlet_p is how a pressure-changing unit's outlet pressure moves: up by
// its delta_P, or down where sign is −1.
fn (at Moving) outlet_p(mode PressureMode, sign f64) []f64 {
	if mode == .outlet_p {
		return at.input('outlet_P')
	}
	mut out := at.tangents[0].p.clone()
	for j, x in at.input('delta_P') {
		out[j] += sign * x
	}
	return out
}

// exact_inputs are its pressure's.
pub fn (v Valve) exact_inputs() []string {
	return ['outlet_P', 'delta_P', 'opening', 'Kv', 'xT', 'FL']
}

// tangents keeps the inlet's flows and enthalpy.
pub fn (v Valve) tangents(at Moving) !UnitTangents {
	return UnitTangents{
		outlets: [
			Tangent{
				n: at.tangents[0].n.clone()
				p: at.outlet_p(v.mode, -1.0)
				h: at.tangents[0].h.clone()
			},
		]
	}
}

// exact_inputs are its specification and its pressure drop.
pub fn (h Heater) exact_inputs() []string {
	return ['outlet_T', 'delta_T', 'duty', 'outlet_vapour_fraction', 'pressure_drop']
}

// tangents adds the duty's to the inlet's enthalpy, or, where the outlet's
// state is given, takes the duty from that state's enthalpy.
pub fn (h Heater) tangents(at Moving) !UnitTangents {
	inlet, g, outlet := at.inlets[0], at.tangents[0], at.outcome.outlets[0]
	m := at.m
	mut t := Tangent{
		n: g.n.clone()
		p: g.p.clone()
		h: g.h.clone()
	}
	for j, x in at.input('pressure_drop') {
		t.p[j] -= x
	}
	mut duty := at.input('duty').clone()
	if h.mode == .duty {
		for j in 0 .. m {
			t.h[j] += duty[j]
		}
		return UnitTangents{
			outlets: [t]
			energy:  [duty]
		}
	}
	mut held := [flash.Held.p, .t]!
	mut second := at.input('outlet_T').clone()
	if h.mode == .delta_t {
		s := state_tangents(at.fl, inlet, g) or { return no_derivative(h.name, err) }
		for j, x in at.input('delta_T') {
			second[j] = s.t[j] + x
		}
	} else if h.mode == .outlet_vapour_fraction {
		held = [flash.Held.p, .beta]!
		second = at.input('outlet_vapour_fraction').clone()
	}
	mut notes := []string{}
	if h.mode != .outlet_vapour_fraction {
		notes = at.edge(outlet.result, 'its outlet')
	} else if h.value in [0.0, 1.0] && second.any(it != 0.0) {
		// Held at its bubble or its dew point it stays there, whatever else
		// moves.
		notes << 'its outlet has a vapour fraction of ${h.value}, which moves one way alone'
	}
	s := outlet.result.tangents(at.fl, inlet.total(), held, flash.Moves{t.n, t.p, second}) or {
		return no_derivative(h.name, err)
	}
	t.h = s.h()
	for j in 0 .. m {
		duty[j] = t.h[j] - g.h[j]
	}
	return UnitTangents{
		outlets: [t]
		energy:  [duty]
		notes:   notes
	}
}

// exact_inputs are its pressure's and its efficiency.
pub fn (u Pump) exact_inputs() []string {
	return ['outlet_P', 'delta_P', 'efficiency']
}

// tangents is of H₁ + V₁·ΔP/η, V₁ the inlet's own volume.
pub fn (u Pump) tangents(at Moving) !UnitTangents {
	inlet, g := at.inlets[0], at.tangents[0]
	s := state_tangents(at.fl, inlet, g) or { return no_derivative(u.name, err) }
	dv, dp2, d_eff := s.v(), at.outlet_p(u.mode, 1.0), at.input('efficiency')
	rise := at.outcome.outlets[0].p - inlet.p
	v := inlet.total() * inlet.v
	mut t := Tangent{
		n: g.n.clone()
		p: dp2
		h: g.h.clone()
	}
	mut work := []f64{len: at.m}
	for j in 0 .. at.m {
		work[j] = (dv[j] * rise + v * (dp2[j] - g.p[j]) - v * rise * d_eff[j] / u.efficiency) / u.efficiency
		t.h[j] += work[j]
	}
	return UnitTangents{
		outlets: [t]
		energy:  [work]
	}
}

// Potentials are a state's enthalpy's slopes at a fixed entropy, whatever
// its phases: dH = T·dS + W·dP + Σgᵢ·dnᵢ. gᵢ is a chemical potential less
// RT·ln zᵢ, whose part cancels between two states of one composition, so a
// component that isn't there has one too: fᵢ/zᵢ is P over the phases' shares
// over φᵢ. W is the volume, or 0 of a phase whose ln φ don't feel the
// pressure (thermo.OwnVolumes).
struct Potentials {
	w f64
	g []f64
}

fn potentials(fl thermo.Fluid, r flash.FlashResult) Potentials {
	mut w := 0.0
	mut shares := []f64{len: r.z.len}
	m := fl.model
	for ph in r.phases {
		if ph.fraction == 0.0 {
			continue
		}
		mut v := ph.state.v
		if m is thermo.OwnVolumes {
			if _ := m.own_volumes(ph.state) {
				v = 0.0
			}
		}
		w += ph.fraction * v
		for i, x in ph.state.ln_phi {
			shares[i] += ph.fraction * math.exp(-x)
		}
	}
	t := r.t
	mut g := []f64{len: r.z.len}
	for i, ig in fl.ideal {
		h := (ig.dhf or { 0.0 }) + ig.cp.int_cp(thermo.t_ref, t)
		s := (ig.s0 or { 0.0 }) + ig.cp.int_cp_over_t(thermo.t_ref, t)
		g[i] = h - t * s + thermo.r_gas * t * math.log(r.p / (thermo.p_ref * shares[i]))
	}
	return Potentials{w, g}
}

// worked_tangents is a compressor's or an expander's: the inlet taken to P₂
// at its own S, and share of that enthalpy's change, 1/η or η, which moves
// by d_share. H at a given S, P and n has the same slopes on both sides of a
// phase's edge, so there's no edge to note.
fn (at Moving) worked_tangents(unit string, dp2 []f64, share f64, d_share []f64) !UnitTangents {
	inlet, g, m := at.inlets[0], at.tangents[0], at.m
	total := inlet.total()
	ideal := isentropic(unit, at.fl, inlet, at.outcome.outlets[0].p)!
	mut dh2 := []f64{len: m} // the ideal outlet's
	if inlet.flows.len == 1 {
		// A pure compound's two phases may differ in G on its model's own
		// line (IF97's), which the identity below hasn't: by its flashes.
		s := state_tangents(at.fl, inlet, g) or { return no_derivative(unit, err) }
		to := ideal.result.tangents(at.fl, total, [flash.Held.p, .s]!, flash.Moves{g.n, dp2, s.s()}) or {
			return no_derivative(unit, err)
		}
		dh2 = to.h()
	} else {
		one, two := potentials(at.fl, inlet.result), potentials(at.fl, ideal.result)
		for j in 0 .. m {
			mut tds := g.h[j] - total * one.w * g.p[j] // T₁·dS
			mut dh := total * two.w * dp2[j]
			for i in 0 .. inlet.flows.len {
				tds -= one.g[i] * g.n[i * m + j]
				dh += two.g[i] * g.n[i * m + j]
			}
			dh2[j] = dh + ideal.t / inlet.t * tds
		}
	}
	mut t := Tangent{
		n: g.n.clone()
		p: dp2.clone()
		h: g.h.clone()
	}
	mut work := []f64{len: m}
	for j in 0 .. m {
		work[j] = share * (dh2[j] - g.h[j]) + d_share[j] * total * (ideal.h - inlet.h)
		t.h[j] += work[j]
	}
	return UnitTangents{
		outlets: [t]
		energy:  [work]
	}
}

// exact_inputs are its pressure's and its efficiency.
pub fn (u Compressor) exact_inputs() []string {
	return ['outlet_P', 'delta_P', 'efficiency']
}

// tangents is of H₁ + (H₂ₛ − H₁)/η.
pub fn (u Compressor) tangents(at Moving) !UnitTangents {
	d := at.input('efficiency').map(-it / (u.efficiency * u.efficiency))
	return at.worked_tangents(u.name, at.outlet_p(u.mode, 1.0), 1.0 / u.efficiency, d)
}

// exact_inputs are its pressure's and its efficiency.
pub fn (u Expander) exact_inputs() []string {
	return ['outlet_P', 'delta_P', 'efficiency']
}

// tangents is of H₁ + η·(H₂ₛ − H₁).
pub fn (u Expander) tangents(at Moving) !UnitTangents {
	return at.worked_tangents(u.name, at.outlet_p(u.mode, -1.0), u.efficiency, at.input('efficiency'))
}

// together is a unit's flash as it was before its phases left by its
// outlets.
fn together(outlets []Stream) (flash.FlashResult, f64) {
	mut total := 0.0
	for s in outlets {
		total += s.total()
	}
	mut z := []f64{len: outlets[0].flows.len}
	mut phases := []flash.Phase{}
	mut beta := 0.0
	mut r := outlets[0].result
	for s in outlets {
		f := s.total() / total
		if f == 0.0 {
			continue
		}
		r = s.result
		for i, x in s.flows {
			z[i] += x / total
		}
		for ph in s.result.phases {
			if ph.fraction == 0.0 {
				continue
			}
			phases << flash.Phase{
				...ph
				fraction: f * ph.fraction
			}
			if ph.label == .vapor {
				beta += f * ph.fraction
			}
		}
	}
	return flash.FlashResult{
		...r
		z:      z
		beta:   beta
		phases: phases
	}, total
}

// separate_tangents is a drum's or a decanter's: the inlets' flash, each of
// its phases' tangent to the outlet that takes its label.
fn (d FlashDrum) separate_tangents(at Moving, takes [][]thermo.PhaseLabel) !UnitTangents {
	b := at.blended(d.outlet_p, at.input('P'))
	r, total := together(at.outcome.outlets)
	nc, m := r.z.len, at.m
	mut held := [flash.Held.p, .t]!
	mut second := at.input('T')
	if d.mode == .duty {
		held = [flash.Held.p, .h]!
		second = b.t.h.clone()
		for j, x in at.input('duty') {
			second[j] += x
		}
	}
	g := r.tangents(at.fl, total, held, flash.Moves{b.t.n, b.t.p, second}) or {
		return no_derivative(d.name, err)
	}
	mut outlets := []Tangent{cap: takes.len}
	mut duty := b.t.h.map(-it)
	for labels in takes {
		mut t := still(nc, m)
		t.p = b.t.p.clone()
		for k, ph in r.phases {
			if ph.label !in labels {
				continue
			}
			for q, x in g.phases[k].n {
				t.n[q] += x
			}
			for j, x in g.phases[k].h {
				t.h[j] += x
				duty[j] += x
			}
		}
		outlets << t
	}
	mut notes := b.notes.clone()
	notes << at.edge(r, 'it')
	return UnitTangents{
		tied:    b.tied
		outlets: outlets
		energy:  [duty]
		notes:   notes
	}
}

// exact_inputs are its T or duty, its pressure, and what only a run asks of its vessel,
// with which a steady answer doesn't move.
pub fn (d FlashDrum) exact_inputs() []string {
	return ['T', 'duty', 'P', 'volume', 'height_to_diameter', 'level', 'start', 'vapour_flow',
		'liquid_flow']
}

// tangents is its flash's, phase by phase.
pub fn (d FlashDrum) tangents(at Moving) !UnitTangents {
	return d.separate_tangents(at, [[thermo.PhaseLabel.vapor], [.liquid, .liquid2]])
}

// exact_inputs are its T or duty, and its pressure.
pub fn (d Decanter) exact_inputs() []string {
	return ['T', 'duty', 'P']
}

// tangents is a flash drum's, each liquid apart.
pub fn (d Decanter) tangents(at Moving) !UnitTangents {
	return d.spec.separate_tangents(at, [[thermo.PhaseLabel.vapor], [.liquid], [.liquid2]])
}

// exact_inputs are its fractions and its outlets' T and P.
pub fn (s ComponentSeparator) exact_inputs() []string {
	return ['fractions', 'T', 'P']
}

// tangents shares each component's, both outlets at the given T and P.
pub fn (s ComponentSeparator) tangents(at Moving) !UnitTangents {
	inlet, g := at.inlets[0], at.tangents[0]
	nc, m := inlet.flows.len, at.m
	dt, dp := at.input('T'), at.input('P')
	mut outlets := [still(nc, m), still(nc, m)]
	for i in 0 .. nc {
		df := at.input('fractions[${i}]')
		for j in 0 .. m {
			first := s.fractions[i] * g.n[i * m + j] + df[j] * inlet.flows[i]
			outlets[0].n[i * m + j] = first
			outlets[1].n[i * m + j] = g.n[i * m + j] - first
		}
	}
	mut duty := g.h.map(-it)
	mut notes := []string{}
	for k, out in at.outcome.outlets {
		outlets[k].p = dp.clone()
		if out.total() > 0.0 {
			moved := out.result.tangents(at.fl, out.total(), [flash.Held.p, .t]!, flash.Moves{outlets[k].n, dp, dt}) or {
				return no_derivative(s.name, err)
			}
			outlets[k].h = moved.h()
			notes << at.edge(out.result, 'out${k + 1}')
		} else {
			outlets[k].h = first_trace(at.fl, outlets[k].n, s.t, s.p, m) or {
				return no_derivative(s.name, err)
			}
		}
		for j, x in outlets[k].h {
			duty[j] += x
		}
	}
	return UnitTangents{
		outlets: outlets
		energy:  [duty]
		notes:   notes
	}
}

// first_trace is how an empty stream's enthalpy moves at T and P as it
// begins to flow: that of what flows, whose composition is each column's own.
// What would flow backwards has its own taken off.
fn first_trace(fl thermo.Fluid, n []f64, t f64, p f64, m int) ![]f64 {
	nc := n.len / m
	mut out := []f64{len: m}
	for j in 0 .. m {
		for sign in [1.0, -1.0] {
			d := []f64{len: nc, init: math.max(sign * n[index * m + j], 0.0)}
			f := numeric.sum(d)
			if f > 0.0 {
				out[j] += sign * f * of_flash(fl, d, flash.pt(fl.model, t, p, d)!).h
			}
		}
	}
	return out
}
