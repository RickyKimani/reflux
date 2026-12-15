// numeric.continuation on curves with closed forms (M12 step 8): a circle,
// a fold, a cusp in a projection, events located on them, and its
// refusals. The step control's counts are held as numbers that can't grow.
import math
import numeric.continuation

// Circle is x² + y² = r².
struct Circle {
	r f64 = 1.0
mut:
	evals int
	// accept stops once the trace has gone more than once round, back
	// within a step of its start
	start        []f64
	refuse_above f64 = math.inf(1) // an eval refuses y above it: a domain
}

fn (mut c Circle) eval(x []f64, mut f []f64, mut jac []f64) ! {
	c.evals++
	if x[1] > c.refuse_above {
		return error('y = ${x[1]} is outside the domain')
	}
	f[0] = x[0] * x[0] + x[1] * x[1] - c.r * c.r
	jac[0] = 2.0 * x[0]
	jac[1] = 2.0 * x[1]
}

fn (mut c Circle) accept(p continuation.Point) ?string {
	if c.start.len == 0 {
		c.start = p.x.clone()
	}
	if p.s > 6.0 && math.hypot(p.x[0] - c.start[0], p.x[1] - c.start[1]) < 0.3 {
		return 'closed'
	}
	return none
}

// Fold is u² + λ − 1 = 0, x = [u, λ]: λ turns at u = 0.
struct Fold {}

fn (mut c Fold) eval(x []f64, mut f []f64, mut jac []f64) ! {
	f[0] = x[0] * x[0] + x[1] - 1.0
	jac[0] = 2.0 * x[0]
	jac[1] = 1.0
}

fn (mut c Fold) accept(p continuation.Point) ?string {
	if p.x[0] > 2.0 {
		return 'u past 2'
	}
	return none
}

// Cusp is x = z², y = z³, x = [x, y, z]: smooth in space, its projection
// on (x, y) a cusp at the origin, where x and y both turn.
struct Cusp {}

fn (mut c Cusp) eval(x []f64, mut f []f64, mut jac []f64) ! {
	f[0] = x[0] - x[2] * x[2]
	f[1] = x[1] - x[2] * x[2] * x[2]
	jac[0], jac[1], jac[2] = 1.0, 0.0, -2.0 * x[2]
	jac[3], jac[4], jac[5] = 0.0, 1.0, -3.0 * x[2] * x[2]
}

fn (mut c Cusp) accept(p continuation.Point) ?string {
	if p.x[2] > 1.0 {
		return 'z past 1'
	}
	return none
}

// Line is x + 2y = 2.
struct Line {}

fn (mut c Line) eval(x []f64, mut f []f64, mut jac []f64) ! {
	f[0] = x[0] + 2.0 * x[1] - 2.0
	jac[0] = 1.0
	jac[1] = 2.0
}

fn (mut c Line) accept(_ continuation.Point) ?string {
	return none
}

// Nowhere is x² + y² + 1 = 0: no point.
struct Nowhere {}

fn (mut c Nowhere) eval(x []f64, mut f []f64, mut jac []f64) ! {
	f[0] = x[0] * x[0] + x[1] * x[1] + 1.0
	jac[0] = 2.0 * x[0]
	jac[1] = 2.0 * x[1]
}

fn (mut c Nowhere) accept(_ continuation.Point) ?string {
	return none
}

// Tangent is an event: the tangent's kth component, zero at an extremum.
struct Tangent {
	k int
}

fn (e Tangent) at(_ []f64, t []f64) f64 {
	return t[e.k]
}

// Value is an event: x[k] − v.
struct Value {
	k int
	v f64
}

fn (e Value) at(x []f64, _ []f64) f64 {
	return x[e.k] - e.v
}

fn test_a_circle_all_the_way_round() {
	mut c := Circle{}
	tr := continuation.trace(mut c, [1.0, 0.0], 1, true)!
	assert tr.accepted, tr.ended
	assert tr.ended == 'closed'
	// Every point on it to the corrector's tolerance, each tangent a unit
	// one at right angles to the radius.
	mut held := map[int]bool{}
	for p in tr.points {
		assert math.abs(p.x[0] * p.x[0] + p.x[1] * p.x[1] - 1.0) <= 1e-11
		assert math.abs(math.hypot(p.tangent[0], p.tangent[1]) - 1.0) <= 1e-14
		assert math.abs(p.x[0] * p.tangent[0] + p.x[1] * p.tangent[1]) <= 1e-11
		held[p.spec] = true
	}
	// Both variables held in turn: each turns twice on the way round.
	assert held[0] && held[1]
	// Counterclockwise from (1, 0): y increases first.
	assert tr.points[1].x[1] > 0.0
	// The length by chords is the circumference's, short by the chords'
	// sagitta: under it, and within its predictor's error of it.
	mut angle := 0.0
	for i in 1 .. tr.points.len {
		a, b := tr.points[i - 1].x, tr.points[i].x
		angle += math.abs(math.atan2(a[0] * b[1] - a[1] * b[0], a[0] * b[0] + a[1] * b[1]))
	}
	last := tr.points.last()
	assert last.s <= angle
	assert angle - last.s <= 1e-2 * angle
	// Its steps, refused steps and Newton's iterations: numbers that can't
	// grow, as measured.
	assert tr.steps <= 32 && tr.refused <= 0 && tr.newton <= 63, 'steps, refused, newton: ${tr.steps}, ${tr.refused}, ${tr.newton}'
}

fn test_the_hermite_polynomial_between_points_is_the_circle() {
	mut c := Circle{}
	tr := continuation.trace(mut c, [1.0, 0.0], 1, true)!
	mut worst := 0.0
	for i in 1 .. tr.points.len {
		for k in 1 .. 10 {
			x := continuation.hermite(tr.points[i - 1], tr.points[i], f64(k) / 10.0)
			worst = math.max(worst, math.abs(math.hypot(x[0], x[1]) - 1.0))
		}
	}
	// The predictor's target error is 1e-3 over a whole step's
	// extrapolation; inside an interval a cubic is closer (measured 2.4e-5).
	assert worst <= 5e-5, '${worst}'
}

fn test_an_extremum_located_on_the_circle() {
	mut c := Circle{}
	tr := continuation.trace(mut c, [1.0, 0.0], 1, true)!
	// The top, where y's tangent changes sign.
	mut found := 0
	for i in 1 .. tr.points.len {
		a, b := tr.points[i - 1], tr.points[i]
		if (a.tangent[1] > 0.0) != (b.tangent[1] > 0.0) {
			p := continuation.locate(mut c, a, b, Tangent{1})!
			// x is held there, and the event is zero at x = 0 exactly: its
			// rounding.
			assert math.abs(p.x[0]) <= 1e-15, '${p.x}'
			assert math.abs(math.abs(p.x[1]) - 1.0) <= 1e-15
			found++
		}
	}
	// The top and the bottom.
	assert found == 2
}

fn test_a_value_located_on_the_circle() {
	mut c := Circle{}
	tr := continuation.trace(mut c, [1.0, 0.0], 1, true)!
	for i in 1 .. tr.points.len {
		a, b := tr.points[i - 1], tr.points[i]
		if (a.x[0] > 0.3) != (b.x[0] > 0.3) {
			p := continuation.locate(mut c, a, b, Value{0, 0.3})!
			assert math.abs(p.x[0] - 0.3) <= 1e-15
			assert math.abs(math.abs(p.x[1]) - math.sqrt(0.91)) <= 1e-15
			assert p.s > a.s && p.s < b.s + 1e-12
		}
	}
	// locate refuses an event of one sign at both ends.
	if _ := continuation.locate(mut c, tr.points[0], tr.points[1], Value{0, 5.0}) {
		assert false
	} else {
		assert err.msg().contains('same sign')
	}
}

fn test_a_fold_is_passed() {
	mut c := Fold{}
	// From u = −2 along increasing λ: λ rises to 1 at u = 0 and falls.
	tr := continuation.trace(mut c, [-2.0, -3.0], 1, true)!
	assert tr.accepted && tr.ended == 'u past 2'
	mut lambda_max := -math.inf(1)
	for p in tr.points {
		assert math.abs(p.x[0] * p.x[0] + p.x[1] - 1.0) <= 1e-11
		lambda_max = math.max(lambda_max, p.x[1])
	}
	assert lambda_max < 1.0
	// u is held through the turn: λ's tangent is zero there.
	mut turned := false
	for i in 1 .. tr.points.len {
		a, b := tr.points[i - 1], tr.points[i]
		if (a.tangent[1] > 0.0) != (b.tangent[1] > 0.0) {
			p := continuation.locate(mut c, a, b, Tangent{1})!
			assert math.abs(p.x[0]) <= 1e-15
			assert math.abs(p.x[1] - 1.0) <= 1e-15
			turned = true
		}
	}
	assert turned
	assert tr.steps <= 33 && tr.refused <= 2 && tr.newton <= 57, 'steps, refused, newton: ${tr.steps}, ${tr.refused}, ${tr.newton}'
}

fn test_a_cusp_in_a_projection_is_passed() {
	mut c := Cusp{}
	tr := continuation.trace(mut c, [1.0, -1.0, -1.0], 2, true)!
	assert tr.accepted && tr.ended == 'z past 1'
	mut through := false
	for i, p in tr.points {
		z := p.x[2]
		assert math.abs(p.x[0] - z * z) <= 1e-11
		assert math.abs(p.x[1] - z * z * z) <= 1e-11
		if i > 0 && tr.points[i - 1].x[2] < 0.0 && z > 0.0 {
			through = true
		}
	}
	assert through
	// z is monotone: the trace never turned back.
	for i in 1 .. tr.points.len {
		assert tr.points[i].x[2] > tr.points[i - 1].x[2]
	}
	assert tr.steps <= 23 && tr.refused <= 1 && tr.newton <= 37, 'steps, refused, newton: ${tr.steps}, ${tr.refused}, ${tr.newton}'
}

fn test_backwards() {
	mut c := Circle{}
	tr := continuation.trace(mut c, [1.0, 0.0], 1, false)!
	// Clockwise: y falls first.
	assert tr.points[1].x[1] < 0.0
	assert tr.accepted
}

fn test_a_domain_ends_the_trace_failed() {
	mut c := Circle{
		refuse_above: 0.5
	}
	tr := continuation.trace(mut c, [1.0, 0.0], 1, true)!
	assert !tr.accepted
	assert tr.ended.contains('no step longer than'), tr.ended
	for p in tr.points {
		assert p.x[1] <= 0.5
	}
	assert tr.points.last().x[1] > 0.49
	// each failure halves the step, down to 1e-9 with steps taken toward
	// the edge between: refused steps a number that can't grow
	assert tr.refused <= 42, '${tr.refused}'
}

fn test_refusals() {
	mut c := Nowhere{}
	if _ := continuation.trace(mut c, [1.0, 0.0], 1, true) {
		assert false
	} else {
		assert err is continuation.ContinuationError
	}
	mut ci := Circle{}
	if _ := continuation.trace(mut ci, [1.0, 0.0], 2, true) {
		assert false
	} else {
		assert err.msg().contains('not one of')
	}
	for bad in [
		continuation.Params{
			step: 0.0
		},
		continuation.Params{
			step: math.nan()
		},
		continuation.Params{
			tol: -1.0
		},
		continuation.Params{
			max_newton: 0
		},
		continuation.Params{
			max_step: 1e-12
		},
		continuation.Params{
			min_step: 0.0
		},
		continuation.Params{
			xtol: -1.0
		},
		continuation.Params{
			target: 0
		},
		continuation.Params{
			predictor: 0.0
		},
		continuation.Params{
			max_points: 0
		},
	] {
		if _ := continuation.trace(mut ci, [1.0, 0.0], 1, true, bad) {
			assert false
		} else {
			assert err.msg().contains('must be positive')
		}
	}
	// max_points ends it, not accepted.
	tr := continuation.trace(mut ci, [1.0, 0.0], 1, true, max_points: 5)!
	assert !tr.accepted && tr.points.len == 5 && tr.ended == '5 points'
}

fn test_correct() {
	mut c := Circle{}
	p := continuation.correct(mut c, [0.9, 0.5], 0, 0.6)!
	assert p.x[0] == 0.6
	assert math.abs(p.x[1] - 0.8) <= 1e-15
	// tangent's held component positive
	assert p.tangent[0] > 0.0
}

fn test_no_step_bends_past_60_degrees() {
	// a small circle with the predictor's bound loose and long steps
	// allowed: the bend and the chord alone keep each step to the curve, in
	// order round it, turning under 60° a step
	mut c := Circle{
		r: 0.1
	}
	tr := continuation.trace(mut c, [0.1, 0.0], 1, true,
		step:      0.5
		max_step:  0.5
		predictor: 1.0
	)!
	assert tr.accepted, tr.ended
	mut turned := 0.0
	for i in 1 .. tr.points.len {
		a, b := tr.points[i - 1], tr.points[i]
		d := a.tangent[0] * b.tangent[0] + a.tangent[1] * b.tangent[1]
		assert d >= 0.5, '${i}: ${d}'
		// the angle round the circle rises by under 60° a step
		step := math.atan2(a.x[0] * b.x[1] - a.x[1] * b.x[0], a.x[0] * b.x[0] + a.x[1] * b.x[1])
		assert step > 0.0 && step < math.pi / 3.0, '${i}: ${step}'
		turned += step
	}
	assert turned > 2.0 * math.pi
}

fn test_a_first_step_far_from_its_prediction_is_refused() {
	// the first step's predictor is the tangent alone, h²/2r off the unit
	// circle: with the target 1e-4, a step is refused past 4e-4 off, so the
	// first accepted chord is under √(8e-4) = 0.0283, from a step of 0.05
	mut c := Circle{}
	tr := continuation.trace(mut c, [1.0, 0.0], 1, true, predictor: 1e-4)!
	assert tr.refused >= 1
	assert tr.points[1].s <= 0.0283, '${tr.points[1].s}'
}

fn test_newton_held_to_its_count_and_its_rounding() {
	mut c := Circle{
		r: 3.0
	}
	// from far off, two iterations aren't enough
	if p := continuation.correct(mut c, [0.1, 9.0], 0, 0.1, max_newton: 2) {
		assert false, '${p.x}'
	} else {
		assert err.msg().contains('Newton took 2 iterations'), err.msg()
	}
	// a tolerance below F's rounding: Newton stops moving with |F| above
	// 1e3 times it, and says so
	mut stalled := 0
	for k in 1 .. 20 {
		if _ := continuation.correct(mut c, [0.1 * f64(k), 2.9], 0, 0.1 * f64(k), tol: 1e-20) {
		} else {
			assert err.msg().contains('stopped moving') || err.msg().contains('Newton took'), err.msg()
			if err.msg().contains('stopped moving') {
				stalled++
			}
		}
	}
	assert stalled > 0
}

// Steep is an event: exp(20(x[k] − v)) − 1, so convex that regula falsi
// alone keeps one end.
struct Steep {
	k int
	v f64
}

fn (e Steep) at(x []f64, _ []f64) f64 {
	return math.exp(20.0 * (x[e.k] - e.v)) - 1.0
}

fn test_locate_s_cost() {
	// the Illinois method's evaluations locating the circle's top and a
	// value on it, a number that can't grow
	mut c := Circle{}
	tr := continuation.trace(mut c, [1.0, 0.0], 1, true)!
	c.evals = 0
	for i in 1 .. tr.points.len {
		a, b := tr.points[i - 1], tr.points[i]
		if (a.tangent[1] > 0.0) != (b.tangent[1] > 0.0) {
			continuation.locate(mut c, a, b, Tangent{1})!
		}
		if (a.x[0] > 0.3) != (b.x[0] > 0.3) {
			continuation.locate(mut c, a, b, Value{0, 0.3})!
			p := continuation.locate(mut c, a, b, Steep{0, 0.3})!
			assert math.abs(p.x[0] - 0.3) <= 1e-15
		}
	}
	assert c.evals <= 560, '${c.evals}'
}

fn test_a_step_grows_at_most_twofold() {
	// a line, where the predictor is exact and Newton takes one iteration:
	// only the clamp keeps each chord within twice the last (the step is
	// the predicted one, which Newton moves by 1e-8 of it)
	mut c := Line{}
	tr := continuation.trace(mut c, [0.0, 1.0], 0, true, step: 1e-4, max_step: 1e3, max_points: 20)!
	assert tr.points.len >= 4
	for i in 2 .. tr.points.len {
		a, b, d := tr.points[i - 2], tr.points[i - 1], tr.points[i]
		before := math.hypot(b.x[0] - a.x[0], b.x[1] - a.x[1])
		after := math.hypot(d.x[0] - b.x[0], d.x[1] - b.x[1])
		assert after <= 2.0 * before * (1.0 + 1e-7), '${i}: ${after / before}'
	}
}

// between looks inside a step: a point on the circle at each fraction of
// a step, s and its tangent as the trace's, and a value crossed twice
// inside one step (y = 0.995 near the top, both crossings 0.2 apart in x
// within a step 0.1 long or more) found between points both above it.
fn test_between_points_of_a_step() {
	mut c := Circle{}
	tr := continuation.trace(mut c, [1.0, 0.0], 1, true)!
	mut worst := 0.0
	for i in 1 .. tr.points.len {
		a, b := tr.points[i - 1], tr.points[i]
		for k in 1 .. 8 {
			p := continuation.between(mut c, a, b, f64(k) / 8.0)!
			// on the circle to Newton's tolerance
			worst = math.max(worst, math.abs(p.x[0] * p.x[0] + p.x[1] * p.x[1] - 1.0))
			// the variable held is the one changing most across the step
			held := if math.abs(b.x[1] - a.x[1]) > math.abs(b.x[0] - a.x[0]) { 1 } else { 0 }
			assert p.spec == held, '${p.spec} ${held}'
			// the tangent turns the trace's way, and s lies between
			assert p.tangent[0] * a.tangent[0] + p.tangent[1] * a.tangent[1] > 0.0
			assert p.s > a.s && p.s < b.s + 1e-12, '${a.s} ${p.s} ${b.s}'
		}
	}
	assert worst <= 1e-10, '${worst}'
	// the top's step: a line y = y0 just below the top meets the circle
	// twice inside it; the trace's points both sides lie below it, and
	// between's eighths find both crossings
	for i in 1 .. tr.points.len {
		a, b := tr.points[i - 1], tr.points[i]
		if !((a.tangent[1] > 0.0) != (b.tangent[1] > 0.0)) || a.x[1] < 0.0 {
			continue
		}
		top := math.max(a.x[1], b.x[1])
		y0 := 0.5 * (top + 1.0)
		assert a.x[1] < y0 && b.x[1] < y0
		mut prev := a
		mut crossings := 0
		for k in 1 .. 9 {
			p := if k < 8 { continuation.between(mut c, a, b, f64(k) / 8.0)! } else { b }
			if (prev.x[1] > y0) != (p.x[1] > y0) {
				q := continuation.locate(mut c, prev, p, Value{1, y0})!
				assert math.abs(q.x[1] - y0) <= 1e-15
				crossings++
			}
			prev = p
		}
		assert crossings == 2
	}
	// its refusals
	for u in [0.0, 1.0, -0.5, math.nan()] {
		if _ := continuation.between(mut c, tr.points[0], tr.points[1], u) {
			assert false
		} else {
			assert err.msg().contains('inside (0, 1)')
		}
	}
	short := continuation.Point{
		x:       [1.0]
		tangent: [1.0]
	}
	if _ := continuation.between(mut c, tr.points[0], short, 0.5) {
		assert false
	} else {
		assert err.msg().contains('different numbers')
	}
	if _ := continuation.between(mut c, tr.points[0], tr.points[1], 0.5, step: 0.0) {
		assert false
	} else {
		assert err.msg().contains('must be positive')
	}
}
