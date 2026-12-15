// Package continuation traces a curve, n equations F(x) = 0 in n + 1
// unknowns, from a point on it (M12's D12): the envelopes, saturation lines,
// binary diagrams and spinodals of the `envelope` module.
//
// A step is a length along the curve. Its predictor is the cubic Hermite
// polynomial through the last two points and their unit tangents (the
// tangent alone on the first step), extrapolated by that length; its
// corrector is Newton on F(x) = 0 with one variable held at its predicted
// value, the one changing fastest along the tangent (Michelsen 1980's
// choice), so a turning point in any one variable is passed by holding
// another. The step grows or shrinks by Newton's iterations and the
// predictor's error. Each point the trace keeps is handed to the curve's
// accept, which may end the trace with its reason.
//
// It's a submodule of `numeric`, as `water.if97` is of `water`: what it
// solves is an interface (`numeric`'s rule, no closures), and nothing in
// `numeric` imports it.
module continuation

import math
import numeric

// Curve is a curve F(x) = 0, n equations in n + 1 unknowns. Its methods
// take a `mut` receiver, so a curve may keep what it learns along the
// trace (which branch a phase is on, say).
pub interface Curve {
	// eval writes F(x), n values, into f and its Jacobian ∂Fᵢ/∂xⱼ, n×(n+1)
	// row-major, into jac. An error says x is outside the curve's domain;
	// the step is then shortened.
mut:
	eval(x []f64, mut f []f64, mut jac []f64) !
	// accept is told of each point the trace keeps, the first included,
	// and returns a reason to end the trace there, or none to go on.
	accept(p Point) ?string
}

// Event is a function along a curve, whose zeros locate finds: a
// variable's value, or a tangent's component (an extremum).
pub interface Event {
	at(x []f64, tangent []f64) f64
}

// Point is a point on the curve.
pub struct Point {
pub:
	x       []f64
	tangent []f64 // the unit tangent dx/ds, in the trace's direction
	s       f64   // the length along the trace from its first point, by chords
	spec    int   // the variable held by the corrector
	newton  int   // Newton's iterations at this point
}

// Params are the trace's options.
@[params]
pub struct Params {
pub:
	step     f64 = 0.05  // the first step's length
	min_step f64 = 1e-9  // a step shorter than this ends the trace, failed
	max_step f64 = 0.5   // the longest step
	tol      f64 = 1e-11 // converged when every |Fᵢ| ≤ tol
	// or when a Newton step moves no xⱼ by more than xtol·max(|xⱼ|, 1),
	// with every |Fᵢ| ≤ 1e3·tol
	xtol       f64 = 1e-14
	max_newton int = 8 // a corrector's iterations; more refuses the step
	target     int = 3 // the iterations a step aims at
	// the predictor's error a step aims at, as a length; four times it
	// refuses the step
	predictor  f64 = 1e-3
	max_points int = 5000
}

// Trace is a traced curve and why it ended.
pub struct Trace {
pub:
	points []Point
	ended  string // the reason the trace stopped
	// whether accept ended it (true), or the trace could go no further
	// (false: a step below min_step, or max_points)
	accepted bool
	steps    int // steps taken, kept or refused
	refused  int // steps refused and taken again shorter
	newton   int // Newton's iterations over every corrector
}

// ContinuationError is a failure before the trace has a point: the start
// doesn't converge, or the curve's Jacobian has no tangent there.
pub struct ContinuationError {
	Error
pub:
	reason string
}

// msg is the reason.
pub fn (e ContinuationError) msg() string {
	return 'continuation: ${e.reason}'
}

fn fail(reason string) IError {
	return ContinuationError{
		reason: reason
	}
}

// trace follows the curve from x0, held at x0[spec] for its first point,
// in the direction that increases x[spec] (forward) or decreases it.
pub fn trace(mut c Curve, x0 []f64, spec int, forward bool, params Params) !Trace {
	check(params)!
	if spec < 0 || spec >= x0.len {
		return fail('the variable held, ${spec}, is not one of the ${x0.len} unknowns')
	}
	first := correct(mut c, x0, spec, x0[spec], params)!
	sign := if forward { 1.0 } else { -1.0 }
	t0 := if first.tangent[spec] * sign < 0.0 {
		first.tangent.map(-it)
	} else {
		first.tangent
	}
	mut points := [Point{
		...first
		tangent: t0
	}]
	if why := c.accept(points[0]) {
		return Trace{
			points:   points
			ended:    why
			accepted: true
			newton:   first.newton
		}
	}
	mut h := math.min(params.step, params.max_step)
	mut steps, mut refused, mut newton := 0, 0, first.newton
	for points.len < params.max_points {
		last := points.last()
		prev := if points.len > 1 { points[points.len - 2] } else { last }
		steps++
		pred := predict(prev, last, points.len > 1, h)
		k := fastest(pred.t)
		p := corrected(mut c, pred.x, k, pred.x[k], params) or {
			refused++
			h *= 0.5
			if h < params.min_step {
				return Trace{
					points:  points
					ended:   'no step longer than ${params.min_step} converges from s = ${last.s}: ${err.msg()}'
					steps:   steps
					refused: refused
					newton:  newton
				}
			}
			continue
		}
		newton += p.newton
		// The new point's tangent, oriented along the old one. A bend
		// sharper than 60° in one step, or a point far from where the
		// predictor put it, means the step jumped: shorten it.
		mut t := p.tangent.clone()
		mut d := dot(t, last.tangent)
		if d < 0.0 {
			t = t.map(-it)
			d = -d
		}
		chord := distance(p.x, last.x)
		err_pred := distance(p.x, pred.x)
		if d < 0.5 || chord > 2.0 * h || err_pred > 4.0 * params.predictor {
			refused++
			h *= 0.5
			if h < params.min_step {
				return Trace{
					points:  points
					ended:   'the curve turns or jumps within ${params.min_step} of s = ${last.s}'
					steps:   steps
					refused: refused
					newton:  newton
				}
			}
			continue
		}
		pt := Point{
			x:       p.x
			tangent: t
			s:       last.s + chord
			spec:    k
			newton:  p.newton
		}
		points << pt
		if why := c.accept(pt) {
			return Trace{
				points:   points
				ended:    why
				accepted: true
				steps:    steps
				refused:  refused
				newton:   newton
			}
		}
		// The next step: by Newton's iterations, and by the predictor's
		// error, which goes as h⁴ with the Hermite predictor (h² on the
		// first step, the tangent alone).
		f_newton := if p.newton < params.target {
			2.0
		} else if p.newton == params.target {
			1.25
		} else if p.newton == params.target + 1 {
			1.0
		} else if p.newton == params.target + 2 {
			0.7
		} else {
			0.5
		}
		order := if points.len > 2 { 4.0 } else { 2.0 }
		f_pred := if err_pred > 0.0 {
			math.pow(params.predictor / err_pred, 1.0 / order)
		} else {
			2.0
		}
		// at most twice the chord: Newton's factor is at most 2
		h = math.max(chord * math.min(f_newton, f_pred), 0.2 * chord)
		h = math.min(h, params.max_step)
		if h < params.min_step {
			h = params.min_step
		}
	}
	return Trace{
		points:  points
		ended:   '${params.max_points} points'
		steps:   steps
		refused: refused
		newton:  newton
	}
}

// correct is the point on the curve with x[k] = value, by Newton from x0,
// with its unit tangent (oriented with its kth component positive, or its
// largest one where that's zero).
pub fn correct(mut c Curve, x0 []f64, k int, value f64, params Params) !Point {
	check(params)!
	if k < 0 || k >= x0.len {
		return fail('the variable held, ${k}, is not one of the ${x0.len} unknowns')
	}
	return corrected(mut c, x0, k, value, params)
}

fn corrected(mut c Curve, x0 []f64, k int, value f64, params Params) !Point {
	m := x0.len
	n := m - 1
	mut x := x0.clone()
	x[k] = value
	mut f := []f64{len: n}
	mut jac := []f64{len: n * m}
	mut a := []f64{len: m * m}
	mut rhs := []f64{len: m}
	mut it := 0
	for {
		c.eval(x, mut f, mut jac) or { return fail('F at ${x}: ${err.msg()}') }
		for v in f {
			if !math.is_finite(v) {
				return fail('F at ${x} is not finite')
			}
		}
		res := numeric.max_abs(f)
		if res <= params.tol {
			break
		}
		if it >= params.max_newton {
			return fail('Newton took ${it} iterations, |F| ${res} > ${params.tol}')
		}
		// [J; e_k] Δ = −[F; 0]
		for i in 0 .. n {
			for j in 0 .. m {
				a[i * m + j] = jac[i * m + j]
			}
			rhs[i] = -f[i]
		}
		for j in 0 .. m {
			a[n * m + j] = 0.0
		}
		a[n * m + k] = 1.0
		rhs[n] = 0.0
		lu := numeric.lu_factor(a, m) or { return fail('the Jacobian is singular at ${x}') }
		dx := lu.solve(rhs) or { return fail('the Jacobian is singular at ${x}') }
		mut small := true
		for j in 0 .. m {
			x[j] += dx[j]
			if math.abs(dx[j]) > params.xtol * math.max(math.abs(x[j]), 1.0) {
				small = false
			}
		}
		it++
		if small {
			c.eval(x, mut f, mut jac) or { return fail('F at ${x}: ${err.msg()}') }
			r := numeric.max_abs(f)
			if !(r <= 1e3 * params.tol) {
				return fail('Newton stopped moving with |F| ${r}')
			}
			break
		}
	}
	t := tangent_of(jac, n, k) or { return fail('no tangent at ${x}: ${err.msg()}') }
	return Point{
		x:       x
		tangent: t
		spec:    k
		newton:  it
	}
}

// tangent_of is the unit tangent from F's Jacobian: J t = 0, by
// [J; e_k] t = e_{n+1}, then normalised, the kth component positive. If the
// system with e_k is singular, the largest component of a first try takes
// its place.
fn tangent_of(jac []f64, n int, k int) ![]f64 {
	m := n + 1
	mut a := []f64{len: m * m}
	for i in 0 .. n {
		for j in 0 .. m {
			a[i * m + j] = jac[i * m + j]
		}
	}
	mut kk := k
	for attempt in 0 .. 2 {
		for j in 0 .. m {
			a[n * m + j] = 0.0
		}
		a[n * m + kk] = 1.0
		mut rhs := []f64{len: m}
		rhs[n] = 1.0
		if lu := numeric.lu_factor(a, m) {
			if t := lu.solve(rhs) {
				norm := math.sqrt(dot(t, t))
				if norm > 0.0 && math.is_finite(norm) {
					next := fastest(t)
					// held far from the fastest: solve again holding it
					if attempt == 0 && math.abs(t[kk]) < 1e-3 * math.abs(t[next]) {
						kk = next
						continue
					}
					return t.map(it / norm)
				}
			}
		}
		if attempt == 0 {
			// e_k is (nearly) in J's row space: try the variable the
			// Jacobian's null space lies along, any other
			kk = (k + 1) % m
		}
	}
	return error('the Jacobian has no one-dimensional null space')
}

struct Predicted {
	x []f64
	t []f64
}

// predict is the predictor at length h past b: the cubic Hermite polynomial
// through a and b, their chord the interval, extrapolated, or b's tangent
// alone on the first step. Its tangent is the polynomial's, normalised.
fn predict(a Point, b Point, hermite_ok bool, h f64) Predicted {
	m := b.x.len
	mut x := []f64{len: m}
	mut t := []f64{len: m}
	hp := b.s - a.s
	if !hermite_ok || !(hp > 0.0) {
		for j in 0 .. m {
			x[j] = b.x[j] + h * b.tangent[j]
		}
		return Predicted{x, b.tangent.clone()}
	}
	u := 1.0 + h / hp
	h00, h10, h01, h11 := 2 * u * u * u - 3 * u * u + 1, u * u * u - 2 * u * u + u, -2 * u * u * u +
		3 * u * u, u * u * u - u * u
	d00, d10, d01, d11 := 6 * u * u - 6 * u, 3 * u * u - 4 * u + 1, -6 * u * u + 6 * u, 3 * u * u - 2 * u
	for j in 0 .. m {
		x[j] = h00 * a.x[j] + h10 * hp * a.tangent[j] + h01 * b.x[j] + h11 * hp * b.tangent[j]
		t[j] = (d00 * a.x[j] + d10 * hp * a.tangent[j] + d01 * b.x[j] + d11 * hp * b.tangent[j]) / hp
	}
	norm := math.sqrt(dot(t, t))
	if norm > 0.0 && math.is_finite(norm) {
		for j in 0 .. m {
			t[j] /= norm
		}
	} else {
		t = b.tangent.clone()
	}
	return Predicted{x, t}
}

// hermite is the cubic Hermite polynomial between consecutive points a and
// b at u in [0, 1]: what the curve is between them, to the trace's
// predictor error.
pub fn hermite(a Point, b Point, u f64) []f64 {
	hp := b.s - a.s
	h00, h10, h01, h11 := 2 * u * u * u - 3 * u * u + 1, u * u * u - 2 * u * u + u, -2 * u * u * u +
		3 * u * u, u * u * u - u * u
	mut x := []f64{len: b.x.len}
	for j in 0 .. x.len {
		x[j] = h00 * a.x[j] + h10 * hp * a.tangent[j] + h01 * b.x[j] + h11 * hp * b.tangent[j]
	}
	return x
}

// locate is the point between consecutive points a and b where the event g
// is zero, g's signs at a and b being opposite. The point is on the curve:
// each trial is corrected with the variable that changes most between a
// and b held, and g's zero is found in that variable by the Illinois
// method, bisecting where it stalls, to the variable's rounding.
pub fn locate(mut c Curve, a Point, b Point, g Event, params Params) !Point {
	check(params)!
	ga := g.at(a.x, a.tangent)
	gb := g.at(b.x, b.tangent)
	if ga == 0.0 {
		return a
	}
	if gb == 0.0 {
		return b
	}
	if !((ga > 0.0) != (gb > 0.0)) {
		return fail('the event has the same sign, ${ga} and ${gb}, at both ends')
	}
	mut k := 0
	for j in 0 .. a.x.len {
		if math.abs(b.x[j] - a.x[j]) > math.abs(b.x[k] - a.x[k]) {
			k = j
		}
	}
	mut lo, mut hi := a.x[k], b.x[k]
	mut glo, mut ghi := ga, gb
	mut best := b
	mut side := 0
	tol := 4e-16 * math.max(math.max(math.abs(lo), math.abs(hi)), 1.0)
	for _ in 0 .. 200 {
		if math.abs(hi - lo) <= tol {
			break
		}
		mut v := (lo * ghi - hi * glo) / (ghi - glo)
		// stay well inside the bracket, or bisect
		w := hi - lo
		if !math.is_finite(v) || (v - lo) / w < 0.01 || (v - lo) / w > 0.99 {
			v = 0.5 * (lo + hi)
		}
		p := at_variable(mut c, a, b, k, v, params)!
		gv := g.at(p.x, p.tangent)
		best = p
		if gv == 0.0 {
			break
		}
		if (gv > 0.0) == (glo > 0.0) {
			lo, glo = v, gv
			if side == -1 {
				ghi *= 0.5
			}
			side = -1
		} else {
			hi, ghi = v, gv
			if side == 1 {
				glo *= 0.5
			}
			side = 1
		}
	}
	return Point{
		...best
		s: a.s + distance(a.x, best.x)
	}
}

// between is the point a fraction u of the way from a to b, consecutive
// points of a trace: the Hermite polynomial there, corrected with the
// variable that changes most between a and b held at the polynomial's
// value, its tangent oriented as a's. It looks inside a step, where an
// event may change sign twice between points of the same sign.
pub fn between(mut c Curve, a Point, b Point, u f64, params Params) !Point {
	check(params)!
	if !(u > 0.0 && u < 1.0) {
		return fail('u = ${u} is not inside (0, 1)')
	}
	if a.x.len != b.x.len || a.tangent.len != a.x.len || b.tangent.len != b.x.len {
		return fail('the two points have different numbers of unknowns')
	}
	mut k := 0
	for j in 0 .. a.x.len {
		if math.abs(b.x[j] - a.x[j]) > math.abs(b.x[k] - a.x[k]) {
			k = j
		}
	}
	x0 := hermite(a, b, u)
	p := corrected(mut c, x0, k, x0[k], params)!
	t := if dot(p.tangent, a.tangent) < 0.0 { p.tangent.map(-it) } else { p.tangent }
	return Point{
		...p
		tangent: t
		s:       a.s + distance(a.x, p.x)
	}
}

// at_variable is the point between consecutive points a and b whose kth
// variable is v: corrected from the Hermite polynomial there, found by
// bisection in u (the variable being monotone between close points), its
// tangent oriented as a's.
fn at_variable(mut c Curve, a Point, b Point, k int, v f64, params Params) !Point {
	mut lo, mut hi := 0.0, 1.0
	up := b.x[k] > a.x[k]
	for _ in 0 .. 60 {
		mid := 0.5 * (lo + hi)
		xm := hermite(a, b, mid)
		if (xm[k] < v) == up {
			lo = mid
		} else {
			hi = mid
		}
	}
	x0 := hermite(a, b, 0.5 * (lo + hi))
	p := corrected(mut c, x0, k, v, params)!
	t := if dot(p.tangent, a.tangent) < 0.0 { p.tangent.map(-it) } else { p.tangent }
	return Point{
		...p
		tangent: t
	}
}

fn check(params Params) ! {
	if !(params.step > 0.0) || !(params.min_step > 0.0) || !(params.max_step >= params.min_step)
		|| !(params.tol > 0.0) || !(params.xtol >= 0.0) || params.max_newton < 1
		|| params.target < 1 || !(params.predictor > 0.0) || params.max_points < 1 {
		return fail('the step lengths, tolerances and counts must be positive')
	}
}

fn fastest(t []f64) int {
	mut k := 0
	for j in 1 .. t.len {
		if math.abs(t[j]) > math.abs(t[k]) {
			k = j
		}
	}
	return k
}

fn dot(a []f64, b []f64) f64 {
	mut s := 0.0
	for j in 0 .. a.len {
		s += a[j] * b[j]
	}
	return s
}

fn distance(a []f64, b []f64) f64 {
	mut s := 0.0
	for j in 0 .. a.len {
		d := a[j] - b[j]
		s += d * d
	}
	return math.sqrt(s)
}
