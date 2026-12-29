module numeric

import json2
import math
import os
import rand
import rand.seed

// Line fits a polynomial of degree n − 1 to points: linear in θ, so its
// minimum is the normal equations' solution, which the test finds by LU.
struct Line {
	t []f64
	y []f64
	n int
}

fn (mut p Line) eval(theta []f64, mut r []f64, mut j []f64) ! {
	for i, t in p.t {
		mut v := 0.0
		for k in 0 .. p.n {
			v += theta[k] * math.pow(t, k)
			j[i * p.n + k] = math.pow(t, k)
		}
		r[i] = v - p.y[i]
	}
}

// A polynomial fit against the normal equations, (AᵀA)·θ = Aᵀy and
// (AᵀA)⁻¹, by LU. The fit stops at the gradient test, |Jₖᵀr| ≤
// gtol·‖Jₖ‖·‖r‖, which leaves θ within Σₗ |(JᵀJ)⁻¹ₖₗ|·gtol·‖Jₗ‖·‖r‖ of the
// minimum: the bound each θₖ is held to, with 1e-12 for the LU's own
// rounding. The inverse is held to 1e-10.
fn test_a_linear_fit_against_the_normal_equations() {
	t := []f64{len: 15, init: 2.0 * f64(index) / 14.0}
	y := t.map(1.0 - 2.0 * it + 0.5 * it * it * it + 0.01 * math.sin(7.0 * it))
	mut p := Line{t, y, 4}
	s := least_squares(mut p, [0.0, 0, 0, 0], t.len)!
	mut ata := []f64{len: 16}
	mut aty := []f64{len: 4}
	for i, ti in t {
		for a in 0 .. 4 {
			aty[a] += math.pow(ti, a) * y[i]
			for b in 0 .. 4 {
				ata[a * 4 + b] += math.pow(ti, a) * math.pow(ti, b)
			}
		}
	}
	f := lu_factor(ata, 4)!
	want := f.solve(aty)!
	norms := column_norms(s.j, t.len, 4)
	rnorm := math.sqrt(s.ssr)
	for k in 0 .. 4 {
		mut bound := 1e-12 * math.max(1.0, math.abs(want[k]))
		for l in 0 .. 4 {
			bound += math.abs(s.inverse[k * 4 + l]) * 1e-10 * norms[l] * rnorm
		}
		assert math.abs(s.theta[k] - want[k]) <= bound, '${k}: ${s.theta[k]} against ${want[k]}, bound ${bound}'
	}
	for c in 0 .. 4 {
		mut e := []f64{len: 4}
		e[c] = 1.0
		col := f.solve(e)!
		for k in 0 .. 4 {
			assert math.abs(s.inverse[k * 4 + c] - col[k]) <= 1e-10 * math.max(1.0, math.abs(col[k])), 'inverse ${k}, ${c}'
		}
	}
	assert s.gradient <= 1e-10
	assert math.abs(s.ssr - dot(s.r, s.r)) == 0.0
}

// Decay fits a·exp(−b·t), nonlinear in b, to points with no noise, so its
// minimum is the exact a and b with nothing left over; b must stay above
// zero, and an evaluation below it fails.
struct Decay {
	t []f64
	y []f64
}

fn (mut p Decay) eval(theta []f64, mut r []f64, mut j []f64) ! {
	if theta[1] <= 0.0 {
		return error('b = ${theta[1]} is not above 0')
	}
	for i, t in p.t {
		e := math.exp(-theta[1] * t)
		r[i] = theta[0] * e - p.y[i]
		j[i * 2] = e
		j[i * 2 + 1] = -theta[0] * t * e
	}
}

// An exponential with exact data, from far off, through a step b refuses.
fn test_an_exact_exponential() {
	t := []f64{len: 12, init: 0.5 * f64(index)}
	y := t.map(3.0 * math.exp(-0.7 * it))
	mut p := Decay{t, y}
	s := least_squares(mut p, [1.0, 0.05], t.len)!
	assert math.abs(s.theta[0] - 3.0) <= 1e-12 && math.abs(s.theta[1] - 0.7) <= 1e-12, '${s.theta}'
	assert s.ssr <= 1e-24
	// Measured: 9 iterations, which can't grow.
	assert s.iterations <= 9, '${s.iterations}'
}

// Rosen is Rosenbrock's function as residuals, 10(x₂ − x₁²) and 1 − x₁,
// whose minimum, (1, 1), has none.
struct Rosen {}

fn (mut p Rosen) eval(x []f64, mut r []f64, mut j []f64) ! {
	r[0] = 10.0 * (x[1] - x[0] * x[0])
	r[1] = 1.0 - x[0]
	j[0], j[1], j[2], j[3] = -20.0 * x[0], 10.0, -1.0, 0.0
}

fn test_rosenbrocks_residuals() {
	mut p := Rosen{}
	s := least_squares(mut p, [-1.2, 1.0], 2)!
	assert math.abs(s.theta[0] - 1.0) <= 1e-12 && math.abs(s.theta[1] - 1.0) <= 1e-12, '${s.theta}'
	// Measured: 22 iterations, which can't grow.
	assert s.iterations <= 22, '${s.iterations}'
}

fn refused(mut p Residuals, theta0 []f64, m int, says string, params LeastSquaresParams) {
	if s := least_squares(mut p, theta0, m, params) {
		assert false, 'fitted ${s.theta}'
	} else {
		assert err is LeastSquaresError, err.msg()
		assert (err as LeastSquaresError).reason.contains(says), err.msg()
	}
}

// What least_squares refuses, each with its reason: a parameter the data
// don't determine, a line's two coefficients given the same column; fewer
// residuals than parameters; a gtol of 0; a start that isn't finite; one
// where the problem fails; and the budget spent.
fn test_refusals() {
	mut same := Line{[0.0, 1, 2, 3], [1.0, 2, 3, 5], 2}
	mut twin := Twin{same}
	refused(mut twin, [0.0, 0], 4, 'parameter 1 is not determined by the data')
	refused(mut same, [0.0, 0], 1, 'at least as many residuals (1) as parameters (2)')
	refused(mut same, [0.0, 0], 4, 'gtol', gtol: 0.0)
	refused(mut same, [math.nan(), 0], 4, 'not finite')
	mut decay := Decay{[0.0, 1, 2], [3.0, 1.5, 0.75]}
	refused(mut decay, [1.0, -1.0], 3, 'at the start: b = -1.0 is not above 0')
	refused(mut decay, [1.0, 0.01], 3, 'not met in 1 iterations', max_iter: 1)
}

// Twin is a Line whose second column repeats its first.
struct Twin {
mut:
	line Line
}

fn (mut p Twin) eval(theta []f64, mut r []f64, mut j []f64) ! {
	for i, _ in p.line.t {
		r[i] = theta[0] + theta[1] - p.line.y[i]
		j[i * 2] = 1.0
		j[i * 2 + 1] = 1.0
	}
}

// Near is a line whose second column is its first but for 1e-13 in one
// row: dependent to rounding, which the refusal must see, not only an
// exact zero on R's diagonal.
struct Near {}

fn (mut p Near) eval(theta []f64, mut r []f64, mut j []f64) ! {
	y := [1.0, 2, 3, 5]
	for i in 0 .. 4 {
		second := if i == 3 { 1.0 + 1e-13 } else { 1.0 }
		r[i] = theta[0] + second * theta[1] - y[i]
		j[i * 2] = 1.0
		j[i * 2 + 1] = second
	}
}

fn test_a_column_dependent_to_rounding() {
	mut p := Near{}
	refused(mut p, [0.0, 0], 4, 'parameter 1 is not determined by the data')
}

// Bard, Kowalik and Rosenbrock's problems of least_squares (Moré, Garbow and
// Hillstrom, 1981), as tools/gen_m13_reconcile.py has them.
struct Bard {
	y []f64 = [0.14, 0.18, 0.22, 0.25, 0.29, 0.32, 0.35, 0.39, 0.37, 0.58, 0.73, 0.96, 1.34, 2.10,
		4.39]
}

fn (mut p Bard) eval(x []f64, mut r []f64, mut j []f64) ! {
	for i, y in p.y {
		u, v := f64(i + 1), f64(15 - i)
		w := math.min(u, v)
		d := v * x[1] + w * x[2]
		r[i] = y - (x[0] + u / d)
		j[i * 3], j[i * 3 + 1], j[i * 3 + 2] = -1.0, u * v / (d * d), u * w / (d * d)
	}
}

struct Kowalik {
	y []f64 = [0.1957, 0.1947, 0.1735, 0.1600, 0.0844, 0.0627, 0.0456, 0.0342, 0.0323, 0.0235,
		0.0246]
	u []f64 = [4.0, 2.0, 1.0, 0.5, 0.25, 0.167, 0.125, 0.1, 0.0833, 0.0714, 0.0625]
}

fn (mut p Kowalik) eval(x []f64, mut r []f64, mut j []f64) ! {
	for i, y in p.y {
		u := p.u[i]
		top, below := u * u + u * x[1], u * u + u * x[2] + x[3]
		r[i] = y - x[0] * top / below
		j[i * 4] = -top / below
		j[i * 4 + 1] = -x[0] * u / below
		j[i * 4 + 2] = x[0] * top * u / (below * below)
		j[i * 4 + 3] = x[0] * top / (below * below)
	}
}

// Within wraps a problem and holds every θ asked for to its bounds.
struct Within {
	lower []f64
	upper []f64
mut:
	inner Residuals
	asked int
}

fn (mut p Within) eval(x []f64, mut r []f64, mut j []f64) ! {
	for k, v in x {
		assert v >= p.lower[k] && v <= p.upper[k], '${v} is outside its bounds'
	}
	p.asked++
	p.inner.eval(x, mut r, mut j)!
}

struct Bounded {
	problem string
	start   []f64
	lower   []?f64
	upper   []?f64
	x       []f64
	at      []int
	ssr     f64
}

struct BoundedFixture {
	bounded []Bounded
}

fn bounded_cases() ![]Bounded {
	path := os.join_path(@VMODROOT, 'testdata', 'm13_reconcile.json')
	return json2.decode[BoundedFixture](os.read_file(path)!)!.bounded
}

// problem_of is a case's problem and how many residuals it has.
fn (c Bounded) problem_of() (int, Residuals) {
	return match c.problem {
		'bard' { 15, Residuals(Bard{}) }
		'kowalik' { 11, Residuals(Kowalik{}) }
		else { 2, Residuals(Rosen{}) }
	}
}

fn (c Bounded) bounds() ([]f64, []f64) {
	return c.lower.map(it or { math.inf(-1) }), c.upper.map(it or { math.inf(1) })
}

// Ten minima within bounds against SciPy's, polished by mpmath. Each parameter's
// bound is the bound exactly, a parameter no bound holds is within its own flatness
// of the minimum, and the bounds are never left on the way.
fn test_minima_within_bounds() {
	cases := bounded_cases()!
	assert cases.len == 10
	for c in cases {
		n := c.x.len
		m, inner := c.problem_of()
		lower, upper := c.bounds()
		mut p := Within{
			lower: lower
			upper: upper
			inner: inner
		}
		s := least_squares(mut p, c.start, m, lower: lower, upper: upper) or {
			assert false, '${c.problem} from ${c.start} in ${lower} to ${upper}: ${err.msg()}'
			return
		}
		println('${c.problem} ${s.at}: ${s.iterations} iterations, ${s.theta}')
		assert s.at == c.at, '${c.problem}: ${s.at} against ${c.at}, at ${s.theta}'
		assert s.evaluations == p.asked
		assert math.abs(s.ssr - c.ssr) <= 1e-13 * math.max(c.ssr, 1e-3), '${c.problem}: ${s.ssr} against ${c.ssr}'
		for k in 0 .. n {
			if c.at[k] != 0 {
				assert s.theta[k] == c.x[k], '${c.problem} ${k}: ${s.theta[k]} is not its bound'
				for l in 0 .. n {
					assert s.inverse[k * n + l] == 0.0 && s.inverse[l * n + k] == 0.0
				}
				continue
			}
			// The gradient test leaves θ within 1e-10·‖r‖·Σ|C|‖Jₗ‖ of the minimum.
			mut allowed := 1e-13 * math.max(1.0, math.abs(c.x[k]))
			norms := column_norms(s.j, m, n)
			for l in 0 .. n {
				allowed += 2.0 * math.abs(s.inverse[k * n + l]) * norms[l] * 1e-10 * math.sqrt(s.ssr)
			}
			assert math.abs(s.theta[k] - c.x[k]) <= allowed, '${c.problem} ${k}: ${s.theta[k]} against ${c.x[k]}, ${allowed} allowed'
		}
	}
}

// A problem's bounds change nothing while they're far away: the same bits.
fn test_bounds_far_away() {
	mut a, mut b := Kowalik{}, Kowalik{}
	start := [0.25, 0.39, 0.415, 0.39]
	free := least_squares(mut a, start, 11)!
	far := least_squares(mut b, start, 11,
		lower: []f64{len: 4, init: -100.0}
		upper: []f64{len: 4, init: 100.0}
	)!
	assert free.theta.map(math.f64_bits(it)) == far.theta.map(math.f64_bits(it))
	assert free.inverse.map(math.f64_bits(it)) == far.inverse.map(math.f64_bits(it))
	assert free.evaluations == far.evaluations && far.at == [0, 0, 0, 0]
	// One list may be left out.
	mut c := Kowalik{}
	half := least_squares(mut c, start, 11, lower: [0.0, 0.2, 0.0, 0.0])!
	assert half.at == [0, -1, 0, 0] && half.theta[1] == 0.2
}

// box_solve against every way of stopping each entry at a bound or leaving it free,
// solved apart: the least of those inside the box. 400 seeded problems, 1 to 5 entries,
// some with no bound on a side and some with 0 on one.
fn test_a_box_against_every_corner_and_face() {
	mut rng := rand.new_default(seed_: seed.time_seed_array(0))
	rng.seed([u32(2026), 1228])
	mut stops := 0
	for trial in 0 .. 400 {
		n := 1 + trial % 5
		m := n + rng.intn(4)!
		mut a := []f64{len: m * n, init: 0.0}
		for i in 0 .. a.len {
			a[i] = rng.f64_in_range(-1.0, 1.0)!
		}
		b := []f64{len: m, init: 0.0}.map(rng.f64_in_range(-1.0, 1.0)! + it)
		mut lo, mut hi := []f64{len: n}, []f64{len: n}
		for k in 0 .. n {
			lo[k] = match rng.intn(5)! {
				0 { math.inf(-1) }
				1 { 0.0 }
				else { -rng.f64_in_range(0.01, 1.0)! }
			}
			hi[k] = match rng.intn(5)! {
				0 { math.inf(1) }
				1 {
					if lo[k] == 0.0 { 1.0 } else { 0.0 }
				}
				else { rng.f64_in_range(0.01, 1.0)! }
			}
		}
		x, at := box_solve(a, m, n, b, lo, hi)!
		mut ways := 1
		for _ in 0 .. n {
			ways *= 3
		}
		mut least := math.inf(1)
		mut best := []f64{}
		for way in 0 .. ways {
			mut side := []int{len: n}
			mut w := way
			for k in 0 .. n {
				side[k] = w % 3 - 1
				w /= 3
			}
			y := on_faces(a, m, n, b, lo, hi, side) or { continue }
			size := misfit(a, m, n, b, y)
			if size < least {
				least, best = size, y.clone()
			}
		}
		for k in 0 .. n {
			assert x[k] >= lo[k] && x[k] <= hi[k], 'trial ${trial}: ${x[k]} is outside ${lo[k]} to ${hi[k]}'
			assert at[k] == 0 || x[k] == if at[k] < 0 { lo[k] } else { hi[k] }, 'trial ${trial}'
			assert math.abs(x[k] - best[k]) <= 1e-9 * math.max(1.0, math.abs(best[k])), 'trial ${trial}: ${x} against ${best}'
			if at[k] != 0 {
				stops++
			}
		}
		assert misfit(a, m, n, b, x) <= least * (1.0 + 1e-14) + 1e-15, 'trial ${trial}'
	}
	// It means nothing unless many stop. Measured: 566 of the 1,200 entries.
	assert stops > 400, '${stops}'
}

// on_faces is the least-squares solution with each entry on its lower bound, −1,
// its upper, 1, or free, 0, if there is one inside the box, by LU on the normal
// equations.
fn on_faces(a []f64, m int, n int, b []f64, lo []f64, hi []f64, side []int) ?[]f64 {
	mut x := []f64{len: n}
	loose := []int{len: n, init: index}.filter(side[it] == 0)
	for k in 0 .. n {
		if side[k] != 0 {
			x[k] = if side[k] < 0 { lo[k] } else { hi[k] }
			if !math.is_finite(x[k]) {
				return none
			}
		}
	}
	if loose.len == 0 {
		return x
	}
	mut rhs := b.clone()
	for i in 0 .. m {
		for k in 0 .. n {
			rhs[i] -= a[i * n + k] * x[k]
		}
	}
	p := loose.len
	mut ata, mut atb := []f64{len: p * p}, []f64{len: p}
	for i in 0 .. m {
		for u, k in loose {
			atb[u] += a[i * n + k] * rhs[i]
			for v, l in loose {
				ata[u * p + v] += a[i * n + k] * a[i * n + l]
			}
		}
	}
	f := lu_factor(ata, p) or { return none }
	z := f.solve(atb) or { return none }
	for u, k in loose {
		if z[u] < lo[k] || z[u] > hi[k] {
			return none
		}
		x[k] = z[u]
	}
	return x
}

fn misfit(a []f64, m int, n int, b []f64, x []f64) f64 {
	mut s := 0.0
	for i in 0 .. m {
		mut v := -b[i]
		for k in 0 .. n {
			v += a[i * n + k] * x[k]
		}
		s += v * v
	}
	return math.sqrt(s)
}

// Leverages against J·(JᵀJ)⁻¹·Jᵀ's own diagonal, on columns of very different sizes;
// they add up to the number of columns. And a row that alone says what a column
// is, whose 1 − h is 0 and not what's left of taking 1 from 1.
fn test_leverages() {
	m, n := 7, 3
	mut j := []f64{len: m * n}
	for i in 0 .. m {
		j[i * n] = 1.0 + 0.1 * i
		j[i * n + 1] = 1e6 * math.sin(f64(i))
		j[i * n + 2] = 1e-5 * f64(i * i)
	}
	c := scaled_inverse(j, m, n)!
	h, left := leverages(j, m, n)
	mut total := 0.0
	for i in 0 .. m {
		mut want := 0.0
		for a in 0 .. n {
			for b in 0 .. n {
				want += j[i * n + a] * c[a * n + b] * j[i * n + b]
			}
		}
		assert math.abs(h[i] - want) <= 1e-13, '${i}: ${h[i]} against ${want}'
		assert math.abs(h[i] + left[i] - 1.0) <= 1e-14
		total += h[i]
	}
	assert math.abs(total - n) <= 1e-13
	// Row 2 alone moves with the second column, all but one part in 1e12.
	nearly := [1.0, 1e-12, 2.0, 0.0, 3.0, 1.0, 4.0, 0.0]
	_, apart := leverages(nearly, 4, 2)
	assert apart[2] > 0.0 && apart[2] < 1e-20, '${apart[2]}'
	none_h, none_left := leverages([]f64{}, 2, 0)
	assert none_h == [0.0, 0.0] && none_left == [1.0, 1.0]
}

// Columns is a linear problem, r = A·θ − y.
struct Columns {
	a []f64
	y []f64
	n int
}

fn (mut p Columns) eval(theta []f64, mut r []f64, mut j []f64) ! {
	for i, y in p.y {
		r[i] = -y
		for k in 0 .. p.n {
			r[i] += p.a[i * p.n + k] * theta[k]
			j[i * p.n + k] = p.a[i * p.n + k]
		}
	}
}

// What the data can't tell apart is named: a column of nothing, one that's twice
// another, and one that's two others together, with the ones it's made of and no
// other.
fn test_what_the_data_cant_tell() {
	fails := fn (a []f64, n int) !(int, []int) {
		m := a.len / n
		mut p := Columns{a, []f64{len: m, init: math.sin(3.0 * f64(index) + 1.0)}, n}
		if s := least_squares(mut p, []f64{len: n, init: 0.5}, m, atol: 1e-8) {
			return error('solved, ${s.theta}')
		} else {
			e := err as LeastSquaresError
			return e.undetermined, e.alike
		}
	}
	mut a := []f64{}
	for i in 0 .. 6 {
		a << [1.0, 0.0, f64(i)]
	}
	k, alike := fails(a, 3)!
	assert k == 1 && alike == [], '${k} ${alike}'
	a = []
	for i in 0 .. 6 {
		x := f64(i)
		a << [math.cos(x), x, 1.0, 2e4 * x]
	}
	k2, alike2 := fails(a, 4)!
	assert k2 == 3 && alike2 == [1], '${k2} ${alike2}'
	a = []
	for i in 0 .. 6 {
		x := f64(i)
		a << [math.cos(x), x, x * x, 1.0, x - 3.0]
	}
	k3, alike3 := fails(a, 5)!
	assert k3 == 4 && alike3 == [1, 3], '${k3} ${alike3}'

	// θ₀ + θ₁ is all that's seen, and the step that shares the change between them
	// stops θ₀ at its most, where nothing pushes it: it isn't held there, and still
	// can't be told from θ₁. The sum's own rounding has either sign.
	for shift in 0 .. 20 {
		mut p := Columns{[]f64{len: 12, init: 1.0}, []f64{len: 6, init: 5.0 + 0.1 * math.sin(f64(index + 7 * shift))}, 2}
		if s := least_squares(mut p, [0.5, 0.5], 6, upper: [1.0, math.inf(1)], atol: 1e-8) {
			assert false, '${shift}: ${s.theta} ${s.at}'
		} else {
			e := err as LeastSquaresError
			assert e.undetermined == 1 && e.alike == [0] && e.theta[0] == 1.0, '${shift}: ${e.msg()} ${e.theta}'
		}
	}
}

// An exact fit has cosines of rounding, which atol sees past. As many residuals
// as parameters, and no answer without it.
fn test_a_fit_with_nothing_left() {
	a := [3.0, 1.0, 1.0, 7.0]
	mut p := Columns{a, [0.1, 0.7], 2}
	s := least_squares(mut p, [100.0, -3.0], 2, atol: 1e-9)!
	assert math.abs(3.0 * s.theta[0] + s.theta[1] - 0.1) <= 1e-9
	assert math.abs(s.theta[0] + 7.0 * s.theta[1] - 0.7) <= 1e-9
	assert s.ssr <= 1e-18
	// atol is in the residuals' own units: a thousandth is met sooner.
	mut q := Kowalik{}
	mut q2 := Kowalik{}
	start := [0.25, 0.39, 0.415, 0.39]
	rough := least_squares(mut q, start, 11, atol: 1e-4)!
	fine := least_squares(mut q2, start, 11)!
	assert rough.iterations < fine.iterations
	assert rough.ssr - fine.ssr <= 2e-8 && rough.ssr > fine.ssr, '${rough.ssr - fine.ssr}'
}

fn test_what_bounds_it_refuses() {
	inf := math.inf(1)
	mut p := Rosen{}
	refused(mut p, [-1.2, 1.0], 2, 'θ0[0] = -1.2 is not within its bounds, -1.0 to +inf',
		lower: [
			-1.0,
			-inf,
		]
	)
	refused(mut p, [-1.2, 1.0], 2, 'θ0[1] = 1.0 is not within its bounds',
		upper: [
			inf,
			0.5,
		]
	)
	refused(mut p, [0.0, 0.0], 2, 'not within its bounds, 0.0 to 0.0',
		lower: [-1.0, 0.0]
		upper: [
			1.0,
			0.0,
		]
	)
	refused(mut p, [0.0, 0.0], 2, 'not within its bounds', lower: [math.nan(), 0.0])
	refused(mut p, [0.0, 0.0], 2, 'each parameter needs its bounds, or none does', lower: [-1.0])
	refused(mut p, [0.0, 0.0], 2, 'atol not negative', atol: -1.0)
	refused(mut p, [0.0, 0.0], 2, 'atol not negative', atol: math.nan())
}

// Fenced is Rosen that fails off its start, as a flowsheet that solves nowhere else, or is
// stopped at its n-th evaluation.
struct Fenced {
	halt_at int
mut:
	evals int
}

fn (mut p Fenced) eval(x []f64, mut r []f64, mut j []f64) ! {
	p.evals++
	if p.evals == p.halt_at {
		return Halt{}
	}
	if p.halt_at == 0 && p.evals > 1 {
		return error('x = ${x[0]} has no answer')
	}
	mut inner := Rosen{}
	inner.eval(x, mut r, mut j)!
}

// A stop ends it at that evaluation, not after a dozen shorter steps; and where no step
// has an answer, it says so and why, not that the residuals are noisy.
fn test_a_stop_and_steps_with_no_answer() {
	for at in [1, 2, 5] {
		mut p := Fenced{
			halt_at: at
		}
		if s := least_squares(mut p, [-1.2, 1.0], 2) {
			assert false, '${s.theta}'
		} else {
			e := err as LeastSquaresError
			assert p.evals == at && e.evaluations == at && e.reason.ends_with('stopped'), e.msg()
		}
	}
	mut p := Fenced{}
	if s := least_squares(mut p, [-1.2, 1.0], 2) {
		assert false, '${s.theta}'
	} else {
		e := err as LeastSquaresError
		assert e.theta == [-1.2, 1.0]
		assert e.reason.starts_with('no step from here has an answer, however short: x = -1.19999')
			&& e.reason.ends_with(' has no answer'), e.reason
	}
}

// box_solve's answers by what makes one right, on problems too many and too large to try
// every face of: within the box, and with ρ = b − a·x, no column free to move has any of ρ
// along it, and none stopped would lower ‖ρ‖ by moving back inside. The columns are from 1e-20
// to 1e20 long, whatever units an input is in, and some nearly combinations of others.
fn test_a_box_by_what_makes_an_answer_right() {
	mut rng := rand.new_default(seed_: seed.time_seed_array(0))
	rng.seed([u32(2027), 1228])
	mut worst := 0.0
	mut stops := 0
	for trial in 0 .. 12000 {
		n := 1 + trial % 8
		m := n + rng.intn(4)!
		size := []f64{len: n, init: 0.0}.map(math.pow(10.0, rng.f64_in_range(-20.0, 20.0)! + it))
		mut a := []f64{len: m * n}
		for i in 0 .. m {
			for k in 0 .. n {
				a[i * n + k] = size[k] * rng.f64_in_range(-1.0, 1.0)!
				if k > 0 && trial % 3 == 0 {
					// A thousandth of its own beside the last one's.
					a[i * n + k] = 1e-3 * a[i * n + k] + a[i * n + k - 1] * size[k] / size[k - 1]
				}
			}
		}
		b := []f64{len: m, init: 0.0}.map(rng.f64_in_range(-1.0, 1.0)! + it)
		mut lo, mut hi := []f64{len: n}, []f64{len: n}
		for k in 0 .. n {
			// One in four starts at its least.
			lo[k] = match rng.intn(4)! {
				0 { math.inf(-1) }
				1 { 0.0 }
				else { -rng.f64() / size[k] }
			}
			hi[k] = if rng.intn(4)! == 0 { math.inf(1) } else { rng.f64() / size[k] }
		}
		x, at := box_solve(a, m, n, b, lo, hi)!
		mut left := b.clone()
		for i in 0 .. m {
			for k in 0 .. n {
				left[i] -= a[i * n + k] * x[k]
			}
		}
		norms := column_norms(a, m, n)
		for k in 0 .. n {
			assert x[k] >= lo[k] && x[k] <= hi[k], '${trial}: ${x} ${lo} ${hi}'
			assert at[k] == 0 || x[k] == (if at[k] < 0 { lo[k] } else { hi[k] }), '${trial}: ${at}'
			mut w := 0.0
			for i in 0 .. m {
				w += a[i * n + k] * left[i]
			}
			// How much of ρ is along the column, or, for one stopped, along it inwards.
			along := if at[k] == 0 { math.abs(w) } else { -f64(at[k]) * w }
			worst = math.max(worst, along / norms[k])
			stops += int(at[k] != 0)
		}
	}
	println('box: ${worst:.1e} along a column at worst')
	// Measured: 7.3e-12, the rounding of a solve whose columns are a thousandth apart, up to
	// eight in a row.
	assert worst <= 3e-11, '${worst}'
	assert stops > 24000, '${stops}'
}

// Mirror is another problem with every parameter's sign changed.
struct Mirror {
mut:
	of Residuals
}

fn (mut p Mirror) eval(theta []f64, mut r []f64, mut j []f64) ! {
	p.of.eval(theta.map(-it), mut r, mut j)!
	for i in 0 .. j.len {
		j[i] = -j[i]
	}
}

// A lower bound and an upper one are each other's mirror: every bounded minimum of the
// fixture's, mirrored, is reached by the same steps.
fn test_lower_and_upper_bounds_mirror() {
	for c in bounded_cases()! {
		m, mut plain := c.problem_of()
		lower, upper := c.bounds()
		mut mirror := Mirror{plain}
		a := least_squares(mut plain, c.start, m, lower: lower, upper: upper)!
		b := least_squares(mut mirror, c.start.map(-it), m,
			lower: upper.map(-it)
			upper: lower.map(-it)
		)!
		assert a.theta == b.theta.map(-it) && a.at == b.at.map(-it), '${c.problem}: ${a.theta} ${b.theta}'
		assert a.iterations == b.iterations
	}
}

// two is a linear problem in two parameters whose residuals are all zero at best, their
// columns nearly alike, the first's scaled.
fn two(best []f64, scale f64) Columns {
	a := [1.0 * scale, 0.9, 0.5 * scale, 0.6, -1.0 * scale, -0.8, 0.2 * scale, 0.1]
	return Columns{a, []f64{len: 4, init: a[2 * index] * best[0] + a[2 * index + 1] * best[1]}, 2}
}

// Bounds of every size from every distance, on either side, the best beyond the bound, on
// it and inside: the bound is met exactly and never passed, a parameter is held only where
// something pushes it, and one that starts at a bound can leave it.
fn test_a_bound_met_exactly() {
	for trial in 0 .. 400 {
		bound := 0.1 + 0.037 * f64(trial)
		far := 0.01 + 0.173 * f64(trial % 17)
		for side in [1.0, -1.0] {
			lower, upper := if side > 0.0 {
				[math.inf(-1), math.inf(-1)], [bound, math.inf(1)]
			} else {
				[-bound, math.inf(-1)], [math.inf(1), math.inf(1)]
			}
			for from in [bound - far, bound] {
				for beyond in [1.0, 0.0, -0.5] {
					mut p := Within{
						lower: lower
						upper: upper
						inner: two([side * (bound + beyond), 0.3], 1.0)
					}
					s := least_squares(mut p, [side * from, 0.0], 4,
						lower: lower
						upper: upper
						atol:  1e-8
					)!
					what := '${side} ${bound} from ${from}, best ${beyond} beyond: ${s.theta} ${s.at}'
					if beyond > 0.0 {
						assert s.theta[0] == side * bound && s.at == [int(side), 0], what
						assert s.inverse[0] == 0.0 && s.inverse[3] > 0.0, what
					} else {
						assert math.abs(s.theta[0] - side * (bound + beyond)) <= 1e-6, what
						assert s.at == [0, 0] && s.inverse[0] > 0.0, what
					}
				}
			}
		}
	}
}

// Every parameter may start at a bound that the best is inside of, and none is taken as held
// there, which would leave nothing to test and end it where it began.
fn test_a_start_at_every_bound() {
	for side in [1.0, -1.0] {
		lower, upper := if side > 0.0 {
			[math.inf(-1), math.inf(-1)], [2.0, 1.0]
		} else {
			[-2.0, -1.0], [math.inf(1), math.inf(1)]
		}
		mut p := two([side * 1.5, side * 0.2], 1.0)
		s := least_squares(mut p, [side * 2.0, side * 1.0], 4,
			lower: lower
			upper: upper
			atol:  1e-8
		)!
		assert math.abs(s.theta[0] - side * 1.5) <= 1e-6 && math.abs(s.theta[1] - side * 0.2) <= 1e-6, '${s.theta}'
	}
}

// A parameter in units a billion times larger or smaller is held at its bound all the same.
fn test_a_bound_in_any_units() {
	for scale in [1e-9, 1.0, 1e9] {
		mut p := two([2.0 / scale, 0.3], scale)
		s := least_squares(mut p, [0.0, 0.0], 4, upper: [1.0 / scale, math.inf(1)], atol: 1e-8)!
		assert s.at == [1, 0] && s.theta[0] == 1.0 / scale, '${scale}: ${s.theta} ${s.at}'
	}
}

// Bounds on one side alone are those with none on the other.
fn test_bounds_on_one_side() {
	none_ := [math.inf(-1), math.inf(-1)]
	mut p := two([2.0, -1.0], 1.0)
	one := least_squares(mut p, [0.0, 0.0], 4, upper: [1.0, 0.5])!
	both := least_squares(mut p, [0.0, 0.0], 4, lower: none_, upper: [1.0, 0.5])!
	assert one.theta == both.theta && one.at == both.at && one.iterations == both.iterations
	low := least_squares(mut p, [3.0, 3.0], 4, lower: [2.5, 0.5])!
	high := least_squares(mut p, [3.0, 3.0], 4, lower: [2.5, 0.5], upper: none_.map(-it))!
	assert low.theta == high.theta && low.at == high.at && low.iterations == high.iterations
}

// What can't be told apart is named by its own place, though a bound holds one before it.
fn test_what_the_data_cant_tell_behind_a_bound() {
	a := [1.0, 0.3, 0.6, 0.2, -1.0, -2.0, 0.1, 0.7, 1.4, 0.9, 0.2, 0.4]
	y := []f64{len: 4, init: a[3 * index] * 5.0 + a[3 * index + 1]}
	mut p := Columns{a, y, 3}
	if s := least_squares(mut p, [0.0, 0.0, 0.0], 4,
		upper: [1.0, math.inf(1), math.inf(1)]
		atol:  1e-8
	) {
		assert false, '${s.theta} ${s.at}'
	} else {
		e := err as LeastSquaresError
		assert e.theta[0] == 1.0 && e.undetermined == 2 && e.alike == [1], '${e.msg()} ${e.alike}'
	}
}

// Shaky is Columns with rounding of its own far above a double's, as a flowsheet's is, or
// residuals that aren't numbers, or a Jacobian with the wrong sign, off its start.
struct Shaky {
	noise  f64
	broken bool
	wrong  bool
	fail   int // an evaluation that fails
mut:
	of    Columns
	evals int
}

fn (mut p Shaky) eval(theta []f64, mut r []f64, mut j []f64) ! {
	p.evals++
	if p.evals == p.fail {
		return error('no answer here')
	}
	p.of.eval(theta, mut r, mut j)!
	for i in 0 .. r.len {
		r[i] += p.noise * math.sin(1e9 * (theta[0] + f64(i)))
	}
	if p.broken && p.evals > 1 {
		r[0] = math.nan()
	}
	if p.wrong {
		for i in 0 .. j.len {
			j[i] = -j[i]
		}
	}
}

// With noise above gtol, atol is what ends it, and what the data can't tell is still named:
// the noise along a column that isn't there doesn't count.
fn test_noise_doesnt_hide_what_the_data_cant_tell() {
	twins := []f64{len: 12, init: math.sin(1.0 + f64(index / 2)) * f64(1 + index % 2)}
	mut p := Shaky{
		noise: 3e-9
		of:    Columns{twins, []f64{len: 6, init: math.cos(2.0 * f64(index))}, 2}
	}
	if s := least_squares(mut p, [0.5, 0.5], 6, atol: 1e-7) {
		assert false, '${s.theta}'
	} else {
		e := err as LeastSquaresError
		assert e.undetermined == 1 && e.alike == [0] && e.iterations <= 10, e.msg()
	}
}

// Why there's no better step: residuals that aren't numbers, or, where every step has an
// answer, noise or a wrong Jacobian, though a step before had none.
fn test_why_no_step_is_better() {
	of := Columns{[1.0, 0.0, 0.0, 1.0, 1.0, 1.0], [1.0, 2.0, 4.0], 2}
	for start in [[0.0, 0.0], [1e-3, 5.0]] {
		for upper in [[]f64{}, [9.0, 9.0]] {
			mut broken := Shaky{
				of:     of
				broken: true
			}
			refused(mut broken, start, 3, 'however short: r or J is not finite', upper: upper)
			// Each step is shorter by twice as much as the last, so even from 0 it's not many.
			assert broken.evals <= 20, '${broken.evals}'
		}
	}
	// Beside the minimum, (4/3, 7/3), so that every step the wrong way is seen to be worse.
	for fail in [0, 2] {
		for upper in [[]f64{}, [9.0, 9.0]] {
			mut wrong := Shaky{
				of:    of
				wrong: true
				fail:  fail
			}
			refused(mut wrong, [1.3, 2.3], 3, 'too noisy for gtol, or J wrong', upper: upper)
		}
	}
}
