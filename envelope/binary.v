module envelope

import flash
import math
import numeric.continuation
import quantity
import thermo

// Diagram is a binary diagram's kind: P–x–y at a T, or T–x–y at a P.
pub enum Diagram {
	pxy
	txy
}

// BinaryPoint is a point of a binary diagram: the liquid's and the
// vapour's mole fractions at the bubble point, both components' (the
// second's 1 − x₁ as the trace computed it, which near x₁ = 1 can't be
// had again from x₁ to its digits).
pub struct BinaryPoint {
pub:
	x []f64
	y []f64
	t f64 // K
	p f64 // Pa
}

// BinaryEnd is why a branch stopped.
pub enum BinaryEnd {
	pure      // at the other pure component
	critical  // at a critical point: the phases became one
	split     // the liquid splits into two
	no_answer // the trace could go no further: ended says why
}

// Branch is one trace from a pure component.
pub struct Branch {
pub:
	from   int // the component it starts from pure, 0 or 1
	points []BinaryPoint
	end    BinaryEnd
	ended  string
	// for a split, the first component's liquid fraction where the liquid
	// becomes unstable, bracketed to 1e-9 between the last stable point and
	// the first unstable one
	split_x ?f64
}

// BinaryAzeotrope is an azeotrope found on a branch and finished by
// flash's azeotrope_p (P–x–y) or azeotrope_t (T–x–y).
pub struct BinaryAzeotrope {
pub:
	x f64 // the first component's mole fraction, liquid and vapour
	t f64 // K
	p f64 // Pa
	// a maximum of P at T and minimum of T at P, y₁ > x₁ below it and
	// y₁ < x₁ above (Gibbs and Konovalov: P rises with x₁ where y₁ > x₁);
	// else maximum boiling
	minimum_boiling bool
}

// BinaryDiagram is a binary diagram: its branches (one from the second
// component pure, then, where that one stopped short, one from the
// first), and the azeotropes on them.
pub struct BinaryDiagram {
pub:
	kind       Diagram
	at         f64 // the T (K) or P (Pa) it's drawn at
	branches   []Branch
	azeotropes []BinaryAzeotrope
	// why a second branch wasn't traced: the first component has no
	// saturation point there, above its critical point say
	notes []string
}

@[params]
pub struct BinaryParams {
pub:
	max_points int = 2000
	// the liquid's stability tested at every point
	stability bool = true
	// stop ends a trace at its next point, refused as cancelled (M14's D14)
	stop Stops = Unstopped{}
}

// pxy is a binary's P–x–y diagram at T (D15): the bubble-point line in
// x, traced by numeric.continuation (D12) from the second component's
// saturation point toward the first's. The unknowns are x₁, ln K₁, ln K₂
// and ln P, the equations
//
//     ln Kᵢ + ln φᵢⱽ(T, P, y) − ln φᵢᴸ(T, P, x) = 0,   y₁ + y₂ = 1,
//
// yᵢ = Kᵢxᵢ, with their Jacobian from the model's ln φ derivatives. Where
// ln K₁ changes sign the line has x = y: flash's azeotrope_p finishes it,
// or, where it finds no two phases there, the trace has reached a critical
// point and stops. The trace stops too where a stability test of the
// liquid finds a second liquid, the boundary bracketed by bisection on x₁,
// and at the first component, x₁ = 1. Where it stops short of that, a
// second branch is traced from the first component's end.
pub fn pxy(model thermo.PhaseModel, t f64, params BinaryParams) !BinaryDiagram {
	if !(t > 0.0) || !math.is_finite(t) {
		return refuse('P–x–y', 'T = ${quantity.said(t, .temperature)}')
	}
	return diagram(model, .pxy, t, params)
}

// txy is pxy at P, its unknowns x₁, ln K₁, ln K₂ and ln T, its azeotropes
// finished by flash's azeotrope_t.
pub fn txy(model thermo.PhaseModel, p f64, params BinaryParams) !BinaryDiagram {
	if !(p > 0.0) || !math.is_finite(p) {
		return refuse('T–x–y', 'P = ${quantity.said(p, .pressure)}')
	}
	return diagram(model, .txy, p, params)
}

fn diagram(model thermo.PhaseModel, kind Diagram, at f64, params BinaryParams) !BinaryDiagram {
	what := if kind == .pxy { 'P–x–y' } else { 'T–x–y' }
	m := thermo.for_one_thread(model)
	if m.components().len != 2 {
		return refuse(what, 'a binary diagram needs two components, not ${m.components().len}')
	}
	if params.max_points < 2 {
		return refuse(what, 'max_points must be at least 2')
	}
	mut branches := []Branch{}
	mut azeotropes := []BinaryAzeotrope{}
	mut notes := []string{}
	mut stop := params.stop
	first, az := trace_branch(m, kind, at, 1, params) or {
		return refuse(what, if stop.stop() { 'cancelled' } else { err.msg() })
	}
	branches << first
	azeotropes << az
	if first.end != .pure {
		if second, az2 := trace_branch(m, kind, at, 0, params) {
			branches << second
			for a in az2 {
				if !azeotropes.any(math.abs(it.x - a.x) < 1e-6) {
					azeotropes << a
				}
			}
		} else {
			notes << 'no branch from the first component: ${err.msg()}'
		}
	}
	if stop.stop() {
		return refuse(what, 'cancelled')
	}
	return BinaryDiagram{
		kind:       kind
		at:         at
		branches:   branches
		azeotropes: azeotropes
		notes:      notes
	}
}

// BinaryLine is a binary's bubble-point line as a continuation.Curve in
// [x₁, ln K₁, ln K₂, ln τ], τ the P (P–x–y) or T (T–x–y) not held.
struct BinaryLine {
	m         thermo.PhaseModel
	kind      Diagram
	at        f64
	from      int // the pure component it starts at
	stability bool
	max_n     int
mut:
	n        int
	unstable bool // the last point's liquid has a second liquid
	stop     Stops = Unstopped{}
}

fn (c &BinaryLine) tp(v []f64) (f64, f64) {
	tau := math.exp(v[3])
	return if c.kind == .pxy { c.at, tau } else { tau, c.at }
}

fn (mut c BinaryLine) eval(v []f64, mut f []f64, mut jac []f64) ! {
	// an end held by Newton can land an ulp past it
	x1 := if v[0] < 0.0 && v[0] > -1e-14 {
		0.0
	} else if v[0] > 1.0 && v[0] < 1.0 + 1e-14 {
		1.0
	} else {
		v[0]
	}
	// a little past either end, so that a step can reach it
	if !(x1 >= -0.01 && x1 <= 1.01) || !math.is_finite(v[1]) || !math.is_finite(v[2])
		|| math.abs(v[1]) > 700.0 || math.abs(v[2]) > 700.0 || math.abs(v[3]) > 700.0 {
		return error('outside the domain')
	}
	x := [x1, 1.0 - x1]
	k := [math.exp(v[1]), math.exp(v[2])]
	y := [k[0] * x[0], k[1] * x[1]]
	if !(x[0] >= 0.0 && x[1] >= 0.0) {
		return error('a negative mole fraction')
	}
	t, p := c.tp(v)
	sl := c.m.phase(t, p, x, .liquid)!
	sv := c.m.phase(t, p, y, .vapor)!
	dl := c.m.ln_phi_derivs(sl)!
	dv := c.m.ln_phi_derivs(sv)!
	sy := y[0] + y[1]
	dy := [k[0], -k[1]] // ∂y/∂x₁
	for i in 0 .. 2 {
		f[i] = v[1 + i] + sv.ln_phi[i] - sl.ln_phi[i]
		jac[i * 4] = (dv.dn[i * 2] * dy[0] + dv.dn[i * 2 + 1] * dy[1]) / sy - (dl.dn[i * 2] - dl.dn[i * 2 + 1])
		for j in 0 .. 2 {
			jac[i * 4 + 1 + j] = dv.dn[i * 2 + j] * y[j] / sy
		}
		jac[i * 4 + 1 + i] += 1.0
		jac[i * 4 + 3] = if c.kind == .pxy {
			p * (dv.dp[i] - dl.dp[i])
		} else {
			t * (dv.dt[i] - dl.dt[i])
		}
	}
	f[2] = sy - 1.0
	jac[8] = k[0] - k[1]
	jac[9] = y[0]
	jac[10] = y[1]
	jac[11] = 0.0
}

fn (mut c BinaryLine) accept(pt continuation.Point) ?string {
	if c.stop.stop() {
		return 'cancelled'
	}
	c.n++
	x1 := pt.x[0]
	if c.stability && x1 > 0.0 && x1 < 1.0 {
		t, p := c.tp(pt.x)
		if st := flash.stability(c.m, t, p, [x1, 1.0 - x1]) {
			if !st.stable {
				if inc := st.incipient() {
					if inc.tm < -1e-8 {
						c.unstable = true
						return 'the liquid splits'
					}
				}
			}
		}
	}
	// the other end reached, or past it
	if (c.from == 1 && x1 >= 1.0 - 1e-9) || (c.from == 0 && x1 <= 1e-9) {
		return 'at the other pure component'
	}
	if c.n >= c.max_n {
		return 'at ${c.max_n} points'
	}
	return none
}

// liquid_unstable is the liquid's stability at a point, as accept judges.
fn (c &BinaryLine) liquid_unstable(v []f64) bool {
	x1 := v[0]
	t, p := c.tp(v)
	st := flash.stability(c.m, t, p, [x1, 1.0 - x1]) or { return false }
	if st.stable {
		return false
	}
	inc := st.incipient() or { return false }
	return inc.tm < -1e-8
}

// start is the pure component's saturation point: flash's bubble point of
// it, with the absent component's ln K at infinite dilution, corrected
// with x₁ held at its end.
fn (mut c BinaryLine) start() ![]f64 {
	x := if c.from == 1 { [0.0, 1.0] } else { [1.0, 0.0] }
	// the pure component's own saturation point, by flash on the
	// component alone (as a nearly pure feed: flash takes the present ones)
	r := if c.kind == .pxy {
		flash.tvf(c.m, c.at, 0.0, x)!
	} else {
		flash.pvf(c.m, c.at, 0.0, x)!
	}
	t, p := r.t, r.p
	sl := c.m.phase(t, p, x, .liquid)!
	sv := c.m.phase(t, p, x, .vapor)!
	mut v := []f64{len: 4}
	v[0] = x[0]
	v[1] = sl.ln_phi[0] - sv.ln_phi[0]
	v[2] = sl.ln_phi[1] - sv.ln_phi[1]
	v[3] = if c.kind == .pxy { math.log(p) } else { math.log(t) }
	pt := continuation.correct(mut c, v, 0, x[0], tol: 1e-13, max_newton: 20)!
	return pt.x
}

fn trace_branch(m thermo.PhaseModel, kind Diagram, at f64, from int, params BinaryParams) !(Branch, []BinaryAzeotrope) {
	mut c := BinaryLine{
		m:         m
		kind:      kind
		at:        at
		from:      from
		stability: params.stability
		max_n:     params.max_points
		stop:      params.stop
	}
	x0 := c.start()!
	// x₁ rising from the second component, falling from the first
	forward := from == 1
	tr := continuation.trace(mut c, x0, 0, forward,
		step:       0.02
		max_step:   0.1
		max_points: params.max_points
	) or {
		return error('the start: ${err.msg()}')
	}
	mut pts := tr.points.clone()
	mut end := BinaryEnd.no_answer
	mut ended := tr.ended
	mut split_x := ?f64(none)
	mut azeotropes := []BinaryAzeotrope{}
	mut last := pts.len
	// azeotropes, and a critical point, where ln K₁ changes sign
	for i in 1 .. pts.len {
		a, b := pts[i - 1], pts[i]
		if (a.x[1] > 0.0) == (b.x[1] > 0.0) || a.x[1] == 0.0 {
			continue
		}
		// ln K₁ falling through zero as x₁ rises: minimum boiling
		falling := (b.x[1] - a.x[1]) * (b.x[0] - a.x[0]) < 0.0
		// an azeotrope is located and flash finishes it; at a critical
		// point the line meets the trivial solution, where neither can
		if q := continuation.locate(mut c, a, b, LnK1{}) {
			if az := finish_azeotrope(m, kind, at, q.x, falling) {
				azeotropes << az
				continue
			}
		}
		end = .critical
		ended = 'at a critical point between x₁ = ${a.x[0]} and ${b.x[0]}'
		last = i
		break
	}
	if end != .critical && c.unstable {
		// the split's boundary: bisection in x₁ between the last stable
		// point and the first unstable one
		a, b := pts[pts.len - 2], pts[pts.len - 1]
		mut lo, mut hi := a.x[0], b.x[0]
		mut best := a
		for _ in 0 .. 60 {
			if math.abs(hi - lo) <= 1e-9 {
				break
			}
			mid := 0.5 * (lo + hi)
			u := (mid - a.x[0]) / (b.x[0] - a.x[0])
			q := continuation.correct(mut c, continuation.hermite(a, b, u), 0, mid, tol: 1e-13) or {
				break
			}
			if c.liquid_unstable(q.x) {
				hi = mid
			} else {
				lo = mid
				best = q
			}
		}
		pts[pts.len - 1] = best
		split_x = lo
		end = .split
		ended = 'the liquid splits at x₁ = ${lo}'
	} else if end != .critical && tr.accepted && !c.unstable && tr.ended.starts_with('at the other') {
		// the end exactly: x₁ held at it
		e := continuation.correct(mut c, pts.last().x, 0, if from == 1 { 1.0 } else { 0.0 },
			tol: 1e-13
		) or { return error('the other end: ${err.msg()}') }
		pts[pts.len - 1] = e
		end = .pure
	}
	mut out := []BinaryPoint{}
	for p in pts[..last] {
		t, pr := c.tp(p.x)
		x1 := p.x[0]
		y1 := math.exp(p.x[1]) * x1
		y2 := math.exp(p.x[2]) * (1.0 - x1)
		out << BinaryPoint{
			x: [x1, 1.0 - x1]
			y: [y1 / (y1 + y2), y2 / (y1 + y2)]
			t: t
			p: pr
		}
	}
	return Branch{
		from:    from
		points:  out
		end:     end
		ended:   ended
		split_x: split_x
	}, azeotropes
}

// LnK1 is ln K₁, an event: zero where x = y.
struct LnK1 {}

fn (e LnK1) at(x []f64, _ []f64) f64 {
	return x[1]
}

// finish_azeotrope is flash's azeotrope at the located x, or an error
// where flash finds no two phases there.
fn finish_azeotrope(m thermo.PhaseModel, kind Diagram, at f64, v []f64, minimum_boiling bool) !BinaryAzeotrope {
	x := [v[0], 1.0 - v[0]]
	r := if kind == .pxy {
		flash.azeotrope_p(m, at, x)!
	} else {
		flash.azeotrope_t(m, at, x)!
	}
	mut xa := 0.0
	for ph in r.phases {
		if ph.label != .vapor {
			s := ph.state.n[0] + ph.state.n[1]
			xa = ph.state.n[0] / s
		}
	}
	return BinaryAzeotrope{
		x:               xa
		t:               r.t
		p:               r.p
		minimum_boiling: minimum_boiling
	}
}
