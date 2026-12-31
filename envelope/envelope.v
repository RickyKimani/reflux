module envelope

import flash
import math
import numeric.continuation
import quantity
import thermo

// EnvelopePoint is one point of a line of constant vapour fraction: its T
// and P, and its liquid and vapour, the phases a model gives by those
// labels' roots.
pub struct EnvelopePoint {
pub:
	t       f64   // K
	p       f64   // Pa
	liquid  []f64 // mole fractions
	vapour  []f64 // mole fractions
	k       []f64 // yᵢ/xᵢ, the vapour's over the liquid's
	tangent []f64 // the line's unit tangent in (ln Kᵢ, ln T, ln P)
	// a stability test of the feed at (T, P) finds a phase other than the
	// two: the point is on the equations, inside another phase's region
	metastable bool
}

// Crossing is where a line's K pass through one: its critical point, as
// the limit of the line on either side.
pub struct Crossing {
pub:
	t f64 // K
	p f64 // Pa
}

// Envelope is a line of constant vapour fraction β through z's P–T plane:
// with β = 1 its dew points, through the critical point and on as its
// bubble points; with 0 < β < 1 a quality line.
pub struct Envelope {
pub:
	beta      f64
	z         []f64
	points    []EnvelopePoint
	criticals []Crossing // where its K pass through one, in the trace's order
	// the line's greatest P and greatest T, each located on it: none where
	// the trace ended before them
	cricondenbar   ?EnvelopePoint
	cricondentherm ?EnvelopePoint
	ended          string // why the trace stopped
	complete       bool   // whether it stopped where it was told (below p_start, past t_min)
}

// EnvelopeParams are envelope's options.
@[params]
pub struct EnvelopeParams {
pub:
	beta       f64 = 1.0  // the line's vapour fraction
	p_start    f64 = 1e5  // the start's P, and where the line ends again, Pa
	t_min      f64 = 20.0 // the line ends below it, K
	p_max      f64 = 1e9  // the line ends above it, Pa
	max_points int = 2000
	// whether each point's feed is tested for another phase
	stability bool = true
	// stop ends the trace at its next point, refused as cancelled (M14's D14)
	stop Stops = Unstopped{}
}

// envelope traces z's line of vapour fraction β by Michelsen's (1980)
// method (D14): the unknowns ln Kᵢ, ln T and ln P, the equations
//
//     gᵢ = ln Kᵢ + ln φᵢ(T, P, y) − ln φᵢ(T, P, x) = 0,   Σ(yᵢ − xᵢ) = 0,
//
// xᵢ = zᵢ/(1 − β + βKᵢ), yᵢ = Kᵢxᵢ, their Jacobian from the model's ln φ
// derivatives, traced by numeric.continuation (D12) from the point at
// p_start that flash's dew_t (β = 1), bubble_t (β = 0) or pvf gives, P
// rising. Where every ln K passes through zero, the critical point, the
// phases swap roots, the one with K's largest |ln K| at the start telling
// the side; the crossing is interpolated from two points corrected close
// on each side. The line ends back below p_start, below t_min, above
// p_max, or where it can go no further (ended says which). Its
// cricondenbar and cricondentherm are located where ln P's and ln T's
// tangents are zero.
pub fn envelope(model thermo.PhaseModel, z []f64, params EnvelopeParams) !Envelope {
	m := thermo.for_one_thread(model)
	nc := m.components().len
	if z.len != nc {
		return refuse('envelope', '${z.len} mole fractions for ${nc} components')
	}
	if nc < 2 {
		return refuse('envelope', "a pure fluid's is its saturation line")
	}
	mut sum := 0.0
	for x in z {
		if !(x > 0.0) || !math.is_finite(x) {
			return refuse('envelope', 'every mole fraction must be positive, not ${x}')
		}
		sum += x
	}
	zz := z.map(it / sum)
	beta := params.beta
	if !(beta >= 0.0 && beta <= 1.0) {
		return refuse('envelope', 'a vapour fraction of ${beta}')
	}
	if !(params.p_start > 0.0) || !(params.p_max > params.p_start) || !(params.t_min > 0.0)
		|| params.max_points < 2 {
		return refuse('envelope', 'p_start, p_max, t_min and max_points must be positive, p_max above p_start')
	}
	// the start
	r := if beta == 1.0 {
		flash.dew_t(m, params.p_start, zz) or {
			return refuse('envelope', 'no dew point at ${quantity.said(params.p_start, .pressure)}: ${err.msg()}')
		}
	} else if beta == 0.0 {
		flash.bubble_t(m, params.p_start, zz) or {
			return refuse('envelope', 'no bubble point at ${quantity.said(params.p_start, .pressure)}: ${err.msg()}')
		}
	} else {
		flash.pvf(m, params.p_start, beta, zz) or {
			return refuse('envelope', 'no point of vapour fraction ${beta} at ${quantity.said(params.p_start, .pressure)}: ${err.msg()}')
		}
	}
	x, y := phases_of(r) or { return refuse('envelope', 'the start at ${quantity.said(params.p_start, .pressure)} is not two phases') }
	mut x0 := []f64{len: nc + 2}
	for i in 0 .. nc {
		x0[i] = math.log(y[i] / x[i])
	}
	x0[nc] = math.log(r.t)
	x0[nc + 1] = math.log(params.p_start)
	mut ref := 0
	for i in 1 .. nc {
		if math.abs(x0[i]) > math.abs(x0[ref]) {
			ref = i
		}
	}
	mut c := Line{
		m:         m
		z:         zz
		beta:      beta
		ref:       ref
		sign0:     x0[ref] > 0.0
		p_start:   math.log(params.p_start)
		t_min:     math.log(params.t_min)
		p_max:     math.log(params.p_max)
		stability: params.stability
		stop:      params.stop
	}
	tr := continuation.trace(mut c, x0, nc + 1, true,
		step:       0.05
		max_step:   0.25
		max_points: params.max_points
	) or {
		return refuse('envelope', 'the start: ${err.msg()}')
	}
	if c.stopped {
		return refuse('envelope', 'cancelled')
	}
	if tr.points.len < 2 {
		return refuse('envelope', 'the line has one point: ${tr.ended}')
	}
	mut out := []EnvelopePoint{}
	for i, p in tr.points {
		out << c.point(p.x, p.tangent, c.metastable[i])!
	}
	mut crossings := []Crossing{}
	mut cb, mut ct := ?EnvelopePoint(none), ?EnvelopePoint(none)
	mut cb_v, mut ct_v := math.inf(-1), math.inf(-1)
	for i in 1 .. tr.points.len {
		a, b := tr.points[i - 1], tr.points[i]
		if (a.x[ref] > 0.0) != (b.x[ref] > 0.0) {
			if cr := c.crossing(a, b) {
				crossings << cr
			}
		}
		// the extrema: ln P's (ln T's) tangent from + to −
		for k in [nc + 1, nc] {
			if !(a.tangent[k] > 0.0 && b.tangent[k] <= 0.0) {
				continue
			}
			q := continuation.locate(mut c, a, b, Tangent{k}) or { continue }
			e := c.point(q.x, q.tangent, false)!
			if k == nc + 1 && q.x[k] > cb_v {
				cb_v = q.x[k]
				cb = e
			}
			if k == nc && q.x[k] > ct_v {
				ct_v = q.x[k]
				ct = e
			}
		}
	}
	return Envelope{
		beta:           beta
		z:              zz
		points:         out
		criticals:      crossings
		cricondenbar:   cb
		cricondentherm: ct
		ended:          tr.ended
		complete:       tr.accepted
	}
}

fn phases_of(r flash.FlashResult) !([]f64, []f64) {
	if r.phases.len != 2 {
		return error('not two phases')
	}
	a, b := fractions(r.phases[0].state.n), fractions(r.phases[1].state.n)
	// the vapour is the phase labelled so, or else the second
	if r.phases[0].label == .vapor {
		return b, a
	}
	return a, b
}

fn fractions(n []f64) []f64 {
	mut s := 0.0
	for v in n {
		s += v
	}
	return n.map(it / s)
}

// Line is a line of constant β as a continuation.Curve in
// [ln K₁ … ln K_nc, ln T, ln P].
struct Line {
	m         thermo.PhaseModel
	z         []f64
	beta      f64
	ref       int  // the component whose ln K tells the side of the critical point
	sign0     bool // its ln K's sign at the start
	p_start   f64  // ln P
	t_min     f64  // ln T
	p_max     f64  // ln P
	stability bool
mut:
	metastable []bool
	stop       Stops = Unstopped{}
	stopped    bool
}

// split is x and y at the K in v.
fn (c &Line) split(v []f64) ([]f64, []f64) {
	nc := c.z.len
	mut x := []f64{len: nc}
	mut y := []f64{len: nc}
	for i in 0 .. nc {
		k := math.exp(v[i])
		x[i] = c.z[i] / (1.0 - c.beta + c.beta * k)
		y[i] = k * x[i]
	}
	return x, y
}

// roots is the roots the phases x and y take: x the liquid's and y the
// vapour's on the start's side of the critical point, swapped past it.
fn (c &Line) roots(v []f64) (thermo.Root, thermo.Root) {
	if (v[c.ref] > 0.0) == c.sign0 {
		return thermo.Root.liquid, thermo.Root.vapor
	}
	return thermo.Root.vapor, thermo.Root.liquid
}

fn (mut c Line) eval(v []f64, mut f []f64, mut jac []f64) ! {
	nc := c.z.len
	m := nc + 2
	for e in v {
		if !math.is_finite(e) || math.abs(e) > 700.0 {
			return error('outside the domain')
		}
	}
	t, p := math.exp(v[nc]), math.exp(v[nc + 1])
	x, y := c.split(v)
	rx, ry := c.roots(v)
	sx := c.m.phase(t, p, x, rx)!
	sy := c.m.phase(t, p, y, ry)!
	dx := c.m.ln_phi_derivs(sx)!
	dy := c.m.ln_phi_derivs(sy)!
	mut sum_x, mut sum_y := 0.0, 0.0
	for i in 0 .. nc {
		sum_x += x[i]
		sum_y += y[i]
	}
	mut s := 0.0
	for i in 0 .. nc {
		f[i] = v[i] + sy.ln_phi[i] - sx.ln_phi[i]
		s += y[i] - x[i]
		for j in 0 .. m {
			jac[i * m + j] = 0.0
		}
		jac[i * m + i] = 1.0
		for j in 0 .. nc {
			d := 1.0 - c.beta + c.beta * math.exp(v[j])
			dyj := y[j] * (1.0 - c.beta) / d
			dxj := -c.beta * math.exp(v[j]) * x[j] / d
			jac[i * m + j] += dy.dn[i * nc + j] / sum_y * dyj - dx.dn[i * nc + j] / sum_x * dxj
		}
		jac[i * m + nc] = t * (dy.dt[i] - dx.dt[i])
		jac[i * m + nc + 1] = p * (dy.dp[i] - dx.dp[i])
	}
	f[nc] = s
	for j in 0 .. nc {
		d := 1.0 - c.beta + c.beta * math.exp(v[j])
		jac[nc * m + j] = y[j] / d
	}
	jac[nc * m + nc] = 0.0
	jac[nc * m + nc + 1] = 0.0
}

fn (mut c Line) accept(pt continuation.Point) ?string {
	nc := c.z.len
	if c.stop.stop() {
		c.stopped = true
		c.metastable << false
		return 'cancelled'
	}
	mut meta := false
	if c.stability {
		t, p := math.exp(pt.x[nc]), math.exp(pt.x[nc + 1])
		if st := flash.stability(c.m, t, p, c.z) {
			if !st.stable {
				if inc := st.incipient() {
					meta = inc.tm < -1e-8
				}
			}
		}
	}
	c.metastable << meta
	if pt.x[nc + 1] > c.p_max {
		return 'P above ${quantity.said(math.exp(c.p_max), .pressure)}'
	}
	if pt.x[nc] < c.t_min {
		return 'T below ${quantity.said(math.exp(c.t_min), .temperature)}'
	}
	if c.metastable.len > 1 && pt.x[nc + 1] < c.p_start && pt.tangent[nc + 1] < 0.0 {
		return "P back below the start's"
	}
	return none
}

// point is v as an EnvelopePoint.
fn (c &Line) point(v []f64, tangent []f64, meta bool) !EnvelopePoint {
	nc := c.z.len
	// Σx and Σy are one to the corrector's tolerance: normalised
	x0, y0 := c.split(v)
	x, y := fractions(x0), fractions(y0)
	rx, _ := c.roots(v)
	liquid, vapour := if rx == .liquid { x, y } else { y, x }
	return EnvelopePoint{
		t:          math.exp(v[nc])
		p:          math.exp(v[nc + 1])
		liquid:     liquid
		vapour:     vapour
		k:          []f64{len: nc, init: vapour[index] / liquid[index]}
		tangent:    tangent.clone()
		metastable: meta
	}
}

// crossing is the critical point between a and b, either side of it: the
// line corrected with ln K_ref held at ±δ, and the Hermite polynomial
// between those two points at ln K_ref = 0, found by bisection. The line
// meets the trivial solution (every K one, at any T and P) there, so
// points close to it are ill-conditioned, their error growing as δ
// shrinks, while the polynomial's grows with δ: δ = 0.005 balances them
// (on PR, methane–ethane's crossing 1.5e-11 from Heidemann and Khalil's in
// T at δ = 0.0059, 3.8e-10 at 0.0047, 3.9e-8 at 0.00047, 1.4e-7 at 0.04;
// a seven-component natural gas's within 1.2e-8 for δ from 0.004 to
// 0.008, 2.7e-7 at 0.0009). Should both corrections fail at δ, 0.01,
// 0.0025 and 0.02 are tried in turn.
//
// Where an end lies within δ of the crossing, the polynomial can't reach
// ±δ on its side, and the correction starts from the end itself, which near
// the critical point can run off the line altogether: PC-SAFT's natural gas
// (M12 step 14) has a point 0.0009 past it in ln K, and Newton from there
// at −0.005 went to T = 2e-17 K. So if every δ fails so, each is tried again
// from that end's tangent, extrapolated to ±δ; every crossing found before
// is found as before.
fn (mut c Line) crossing(a continuation.Point, b continuation.Point) ?Crossing {
	for extrapolate in [false, true] {
		for delta in [0.005, 0.01, 0.0025, 0.02] {
			if cr := c.crossing_at(a, b, delta, extrapolate) {
				return cr
			}
		}
	}
	return none
}

// along is p moved along its tangent until its kth variable is value: the
// predictor beyond the trace's end.
fn along(p continuation.Point, k int, value f64) []f64 {
	if p.tangent[k] == 0.0 {
		return p.x.clone()
	}
	h := (value - p.x[k]) / p.tangent[k]
	return []f64{len: p.x.len, init: p.x[index] + h * p.tangent[index]}
}

fn (mut c Line) crossing_at(a continuation.Point, b continuation.Point, delta f64, extrapolate bool) ?Crossing {
	nc := c.z.len
	k := c.ref
	sa := if a.x[k] > 0.0 { 1.0 } else { -1.0 }
	// the starts: the Hermite polynomial where ln K_ref is ±δ, or the end
	// nearer it where it's beyond (or, extrapolating, that end's tangent)
	near_a, near_b := math.abs(a.x[k]) < delta, math.abs(b.x[k]) < delta
	if extrapolate && !near_a && !near_b {
		// nothing to extrapolate: the first pass tried these starts
		return none
	}
	ua := hermite_at(a, b, k, sa * delta)
	ub := hermite_at(a, b, k, -sa * delta)
	start_a := if extrapolate && near_a {
		along(a, k, sa * delta)
	} else {
		continuation.hermite(a, b, ua)
	}
	start_b := if extrapolate && near_b {
		along(b, k, -sa * delta)
	} else {
		continuation.hermite(a, b, ub)
	}
	pa := continuation.correct(mut c, start_a, k, sa * delta,
		tol:        1e-14
		max_newton: 20
	) or { return none }
	pb := continuation.correct(mut c, start_b, k, -sa * delta,
		tol:        1e-14
		max_newton: 20
	) or { return none }
	// both tangents along the trace's direction
	ta := if dot(pa.tangent, a.tangent) < 0.0 { pa.tangent.map(-it) } else { pa.tangent }
	tb := if dot(pb.tangent, a.tangent) < 0.0 { pb.tangent.map(-it) } else { pb.tangent }
	qa := continuation.Point{
		x:       pa.x
		tangent: ta
		s:       0.0
	}
	qb := continuation.Point{
		x:       pb.x
		tangent: tb
		s:       distance(pa.x, pb.x)
	}
	v := continuation.hermite(qa, qb, hermite_at(qa, qb, k, 0.0))
	return Crossing{
		t: math.exp(v[nc])
		p: math.exp(v[nc + 1])
	}
}

// hermite_at is the u in [0, 1] at which the Hermite polynomial between a
// and b has its kth variable at value, by bisection.
fn hermite_at(a continuation.Point, b continuation.Point, k int, value f64) f64 {
	mut lo, mut hi := 0.0, 1.0
	up := b.x[k] > a.x[k]
	for _ in 0 .. 80 {
		mid := 0.5 * (lo + hi)
		if (continuation.hermite(a, b, mid)[k] < value) == up {
			lo = mid
		} else {
			hi = mid
		}
	}
	return 0.5 * (lo + hi)
}

// Tangent is an event: the tangent's kth component, zero at an extremum.
struct Tangent {
	k int
}

fn (e Tangent) at(_ []f64, t []f64) f64 {
	return t[e.k]
}

fn dot(a []f64, b []f64) f64 {
	mut s := 0.0
	for i in 0 .. a.len {
		s += a[i] * b[i]
	}
	return s
}

fn distance(a []f64, b []f64) f64 {
	mut s := 0.0
	for i in 0 .. a.len {
		d := a[i] - b[i]
		s += d * d
	}
	return math.sqrt(s)
}
