module flash

import math
import numeric
import thermo

// A vessel's state (M13's D17): its T, P and phases from what it holds, its
// amounts and energy, and its volume or its pressure, started from the state
// an instant before.
//
// Newton's unknowns are each phase's own amounts, T and ln P, and its system
// is the one derivs.v differentiates an answer by, so the matrix is the same.
// T and P alone wouldn't do: a pure compound boiling has one P for each T, and
// so has a mixture in as many phases as it has compounds and one more.
//
// An answer is returned once its rows hold and its phases are stable. A phase
// that runs out on the way is dropped, and one that's due is given a little of
// what's there and shared out by Newton.

// Hold is what's held: amounts, and two of the whole's own values, one of t, h
// and u, and p or v.
pub struct Hold {
pub:
	n      []f64   // mol of each component
	held   [2]Held // which two
	first  f64     // K, J, or, for p and v, Pa and m³: all of it
	second f64
}

// holding_tol is how closely an answer meets its rows: ln f's gaps, and the
// two held over RT, V, T or P.
const holding_tol = 1e-12

// holding_floor is where rounding may stop it: a row that no longer falls is
// as good as it gets.
const holding_floor = 1e-9

const holding_steps = 60

// holding_edge is the tangent-plane distance, over RT, within which a phase is as good
// as at its edge.
const holding_edge = 1e-9

// Near is a state on the way to an answer, for one mole of all that's held.
struct Near {
	t      f64
	p      f64
	phases []Part
}

// Part is a phase of it: which root it is, and its amounts.
struct Part {
	label thermo.PhaseLabel
	n     []f64
}

fn (p Part) root() thermo.Root {
	return if p.label == .vapor { thermo.Root.vapor } else { thermo.Root.liquid }
}

// Gone is a phase that ran out as Newton went.
struct Gone {
	Error
	phase int
}

fn (g Gone) msg() string {
	return 'phase ${g.phase} ran out'
}

// Settled is Newton's answer with the phases it was given.
struct Settled {
	near  Near
	held  []PhaseDerivs
	state []thermo.State
	steps int
}

// Holding is one such problem, for a mole of what's held.
struct Holding {
	fl   thermo.Fluid
	z    []f64
	held [2]Held
	want [2]f64
}

// holding is the state of what holds these, from r, its state an instant
// before: the amounts it had needn't be r's, nor need its phases.
pub fn (r FlashResult) holding(fluid thermo.Fluid, hold Hold) !FlashResult {
	fl := thermo.Fluid{
		...fluid
		model: thermo.for_one_thread(fluid.model)
	}
	check_feed(fl.model, hold.n)!
	if r.z.len != hold.n.len || r.phases.len == 0 {
		return fail(.bad_input, 'the state to start from has ${r.z.len} components and ${r.phases.len} phases')
	}
	if hold.held[0] !in [.t, .h, .u] || hold.held[1] !in [.p, .v] {
		return fail(.bad_input, "${hold.held[0]} and ${hold.held[1]} aren't what a vessel holds: t, h or u, and p or v")
	}
	total := numeric.sum(hold.n)
	mut want := [hold.first, hold.second]!
	for q, x in want {
		if !math.is_finite(x) || (hold.held[q] in [.t, .p, .v] && !(x > 0.0)) {
			return fail(.bad_input, 'a vessel holding ${hold.held[q]} = ${x}')
		}
		if hold.held[q] !in [.t, .p] {
			want[q] = x / total
		}
	}
	h := Holding{fl, normalised(hold.n), hold.held, want}
	return h.solve(r)
}

fn (h Holding) what() string {
	return 'the state of ${h.held[0]} = ${h.want[0]} and ${h.held[1]} = ${h.want[1]} for a mole'
}

fn (h Holding) solve(r FlashResult) !FlashResult {
	first := h.from(r)
	mut now := first
	mut steps := 0
	// before is the last answer that wasn't stable, by edge, and others are what
	// else to start from should Newton fail on its way from it.
	mut before := Settled{}
	mut edge := math.inf(1)
	mut others := [][]Part{}
	if first.phases.len == 1 {
		// Too far, it may be, for the one phase it was: a liquid that must now fill
		// ten times its volume.
		others << h.halves()
	}
	for _ in 0 .. 24 {
		got := h.newton(now) or {
			if err is Gone {
				if edge <= holding_edge {
					// The phase just added ran out again: it's at its edge, to
					// rounding, and there's none of it.
					return h.answer(before, steps)
				}
				if before.near.phases.len == 0 {
					mut left := now.phases.clone()
					left.delete(err.phase)
					now = Near{
						...now
						phases: left
					}
					continue
				}
			}
			if others.len == 0 {
				return fail(.no_convergence, '${h.what()}: ${err.msg()}')
			}
			start := if before.near.phases.len > 0 { before.near } else { first }
			now = Near{
				...start
				phases: others[0]
			}
			others.delete(0)
			continue
		}
		steps += got.steps
		due, by := h.due(got)!
		if due.len == 0 {
			return h.answer(got, steps)
		}
		if due[0].len > max_phases {
			return fail(.more_phases, '${h.what()}: more than ${max_phases} phases')
		}
		before = got
		edge = by
		now = Near{
			...got.near
			phases: due[0]
		}
		others = due[1..].clone()
	}
	return fail(.no_convergence, '${h.what()}: its phases come and go')
}

// halves is a vapour and a liquid with half of everything each.
fn (h Holding) halves() []Part {
	half := share(h.z, 0.5)
	return [Part{.vapor, half}, Part{.liquid, half}]
}

// from shares what's held now among the phases that were there, as each
// component was shared.
fn (h Holding) from(r FlashResult) Near {
	parts := r.phases.filter(it.fraction > 0.0)
	mut phases := []Part{cap: parts.len}
	for ph in parts {
		mut n := []f64{len: h.z.len}
		for i, z in h.z {
			mut was := 0.0
			for other in parts {
				was += other.fraction * other.state.n[i]
			}
			n[i] = z * if was > 0.0 { ph.fraction * ph.state.n[i] / was } else { ph.fraction }
		}
		phases << Part{ph.label, n}
	}
	return Near{r.t, r.p, phases}
}

// evaluated is each phase at a state, with its derivatives.
fn (h Holding) evaluated(at Near) !([]PhaseDerivs, []thermo.State) {
	mut out := []PhaseDerivs{cap: at.phases.len}
	mut states := []thermo.State{cap: at.phases.len}
	for ph in at.phases {
		total := numeric.sum(ph.n)
		st := h.fl.model.phase(at.t, at.p, ph.n.map(it / total), ph.root())!
		out << phase_derivs(h.fl, st, total, ph.label)!
		states << st
	}
	return out, states
}

// value is the whole's value of what's held.
fn (h Holding) value(held Held, at Near, phases []PhaseDerivs) f64 {
	match held {
		.t { return at.t }
		.p { return at.p }
		else {}
	}
	mut out := 0.0
	for ph in phases {
		out += match held {
			.h { ph.h }
			.u { ph.h - at.p * ph.v }
			else { ph.v }
		}
	}
	return out
}

// gaps are the system's right-hand sides at a state, and the largest of them
// over its own size.
fn (h Holding) gaps(at Near, phases []PhaseDerivs) !([]f64, f64) {
	nc, np := h.z.len, phases.len
	m := h.fl.model
	mut b := []f64{len: np * nc + 2}
	mut worst := 0.0
	for k in 1 .. np {
		if nc == 1 {
			if m is thermo.Saturates {
				b[k - 1] = at.p - m.saturation_p(at.t)!
				worst = math.max(worst, math.abs(b[k - 1]) / at.p)
				continue
			}
		}
		one, two := phases[0], phases[k]
		for i in 0 .. nc {
			if h.z[i] == 0.0 {
				continue
			}
			g := math.log(two.n[i] / two.total) + two.ln_phi[i] - math.log(one.n[i] / one.total) - one.ln_phi[i]
			b[(k - 1) * nc + i] = -g
			worst = math.max(worst, math.abs(g))
		}
	}
	for i in 0 .. nc {
		mut held := 0.0
		for ph in phases {
			held += ph.n[i]
		}
		b[(np - 1) * nc + i] = h.z[i] - held
		worst = math.max(worst, math.abs(h.z[i] - held))
	}
	for q in 0 .. 2 {
		gap := h.want[q] - h.value(h.held[q], at, phases)
		b[np * nc + q] = gap
		size := match h.held[q] {
			.h, .u { thermo.r_gas * at.t }
			else { h.want[q] }
		}
		worst = math.max(worst, math.abs(gap) / size)
	}
	if !math.is_finite(worst) {
		return error("its rows aren't finite")
	}
	return b, worst
}

// newton is the state with these phases. An error says one ran out, or that it
// didn't settle.
fn (h Holding) newton(start Near) !Settled {
	nc, np := h.z.len, start.phases.len
	size := np * nc + 2
	mut at := start
	mut phases, mut states := h.evaluated(at)!
	mut b, mut worst := h.gaps(at, phases)!
	mut last := math.inf(1)
	for it in 0 .. holding_steps {
		if worst <= holding_tol || (worst <= holding_floor && worst >= 0.5 * last) {
			return Settled{at, phases, states, it}
		}
		last = worst
		a, scale := equations(h.fl.model, phases, h.held, -1, at.t, at.p, 0.0)!
		lu := numeric.lu_factor(a, size) or {
			return error("what's held doesn't fix its state at ${at.t} K and ${at.p} Pa (${err.msg()})")
		}
		mut x := lu.solve([]f64{len: size, init: b[index] * scale[index]})!
		for i, z in h.z {
			if z == 0.0 {
				// None of it anywhere, and rounding mustn't make it less.
				for q in 0 .. np {
					x[q * nc + i] = 0.0
				}
			}
		}
		mut step := math.min(1.0, 1.0 / math.max(math.abs(x[size - 1]), 1e-300))
		for q, ph in at.phases {
			for i in 0 .. nc {
				if x[q * nc + i] < 0.0 {
					step = math.min(step, 0.9 * ph.n[i] / -x[q * nc + i])
				}
			}
		}
		// Where the model has no state, or a row isn't finite, half the step.
		mut why := ''
		for _ in 0 .. 12 {
			mut parts := []Part{cap: np}
			for q, ph in at.phases {
				n := []f64{len: nc, init: ph.n[index] + step * x[q * nc + index]}
				if np > 1 && numeric.sum(n) < 1e-12 {
					return Gone{
						phase: q
					}
				}
				parts << Part{ph.label, n}
			}
			next := Near{at.t + step * x[size - 2], at.p * math.exp(step * x[size - 1]), parts}
			why = ''
			new_phases, new_states := h.evaluated(next) or {
				why = err.msg()
				step *= 0.5
				continue
			}
			new_b, new_worst := h.gaps(next, new_phases) or {
				why = err.msg()
				step *= 0.5
				continue
			}
			at, worst = next, new_worst
			phases = unsafe { new_phases }
			states = unsafe { new_states }
			b = unsafe { new_b }
			break
		}
		if why != '' {
			return error('no state on the way from ${at.t} K and ${at.p} Pa: ${why}')
		}
	}
	return error('not settled in ${holding_steps} steps, at ${at.t} K and ${at.p} Pa')
}

// due is what to go on from where the phases it settled with aren't all it has,
// the best start first, and by how much they aren't: the tangent-plane distance.
// None says they're stable. At an answer its phases share one tangent plane, so one
// of them is tested for all.
fn (h Holding) due(got Settled) !([][]Part, f64) {
	at := got.near
	m := h.fl.model
	if at.phases.len == 1 {
		r := pt(m, at.t, at.p, h.z)!
		if r.phases.len == 1 {
			if math.abs(r.phases[0].state.v / got.state[0].v - 1.0) <= 1e-6 {
				return [][]Part{}, 0.0
			}
			// A phase past its limit, a vapour colder than its dew point: the other
			// root is the stable one, and Newton shares what's held between them.
			other := if at.phases[0].label == .vapor { thermo.PhaseLabel.liquid } else { .vapor }
			return [h.with(at, h.z, other), h.halves()], math.inf(1)
		}
		split := r.phases.map(Part{it.label, share(it.state.n, it.fraction)})
		trial := r.stability.incipient() or { return [split], math.inf(1) }
		return [h.with(at, trial.w, h.label(at, trial.w)!), split, h.halves()], -trial.tm
	}
	if h.z.filter(it > 0.0).len == 1 {
		return [][]Part{}, 0.0
	}
	s := stability(m, at.t, at.p, normalised(at.phases[0].n),
		trials: at.phases[1..].map(normalised(it.n))
	)!
	trial := s.incipient() or { return [][]Part{}, 0.0 }
	return [h.with(at, trial.w, h.label(at, trial.w)!)], -trial.tm
}

// label is what a new phase of composition w is.
fn (h Holding) label(at Near, w []f64) !thermo.PhaseLabel {
	label := h.fl.model.phase_label(h.fl.model.phase(at.t, at.p, w, .stable)!)
	return if label == .vapor && at.phases.any(it.label == .vapor) {
		thermo.PhaseLabel.liquid
	} else {
		label
	}
}

// with is at's phases and one more of composition w, a hundredth of what it could take
// from the first.
fn (h Holding) with(at Near, w []f64, label thermo.PhaseLabel) []Part {
	first := at.phases[0]
	mut most := math.inf(1)
	for i, x in w {
		if x > 0.0 {
			most = math.min(most, first.n[i] / x)
		}
	}
	amount := 0.01 * most
	mut out := at.phases.clone()
	out[0] = Part{first.label, []f64{len: w.len, init: first.n[index] - amount * w[index]}}
	out << Part{label, share(w, amount)}
	return out
}

fn share(x []f64, of f64) []f64 {
	return x.map(it * of)
}

// answer is a settled state as a flash's result, its phases named as a flash
// names them (M6's D9).
fn (h Holding) answer(got Settled, steps int) !FlashResult {
	at := got.near
	return labelled(h.fl.model, at.t, at.p, h.z, got.state, got.held.map(it.total), .newton,
		steps, Stability{
			stable: true
		})
}
