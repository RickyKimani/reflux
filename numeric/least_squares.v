module numeric

import math

// Residuals is a nonlinear least-squares problem for least_squares (M8's
// D14): eval writes the residuals r(θ) into r and their Jacobian
// ∂rᵢ/∂θⱼ into j, m×n row-major, or returns an error where θ is outside the
// problem's domain, which shortens the step; a Halt ends it at once. It takes a
// `mut` receiver, as a problem that keeps a workspace needs.
pub interface Residuals {
mut:
	eval(theta []f64, mut r []f64, mut j []f64) !
}

// Halt is an eval's error where someone has stopped it, so that no shorter step
// would do better.
pub struct Halt {
	Error
}

// msg says it was stopped.
pub fn (h Halt) msg() string {
	return 'stopped'
}

// LeastSquaresParams are least_squares' options. gtol is the gradient
// test's: the largest cosine between r and a column of J, which is zero at
// a minimum, whatever the residuals' and the parameters' scales.
//
// atol is a second way to be done (M13's D13), for residuals that can all
// reach zero, whose cosines are then rounding: the fall left in ‖r‖ if J held,
// the length of r's part in J's columns. Where each residual is over its
// standard deviation, no parameter is then further than atol of its own standard
// error from the minimum. 0 leaves it out.
//
// lower and upper are the parameters' bounds, ±∞ for none; both empty is a
// problem with none.
@[params]
pub struct LeastSquaresParams {
pub:
	gtol     f64 = 1e-10
	atol     f64
	max_iter int = 200
	lower    []f64
	upper    []f64
}

// LeastSquaresSolution is a minimum of ½‖r‖²: θ, the residuals and their
// Jacobian there, Σ rᵢ², (JᵀJ)⁻¹ (n×n, which the residuals' variance
// scales into θ's covariance), and the gradient test's value.
//
// at is −1 for a parameter on its lower bound, 1 on its upper and 0 inside:
// one whose bound holds it back, the residuals falling further beyond it. The
// inverse takes it as fixed there, its rows and columns zero.
pub struct LeastSquaresSolution {
pub:
	theta       []f64
	r           []f64
	j           []f64
	ssr         f64
	inverse     []f64
	at          []int
	gradient    f64
	iterations  int
	evaluations int
}

// LeastSquaresError is least_squares' failure: the reason, and the best θ
// reached.
pub struct LeastSquaresError {
	Error
pub:
	reason      string
	theta       []f64
	ssr         f64
	iterations  int
	evaluations int
	// undetermined is the parameter the data don't determine, by index, or
	// -1; and alike, the others it can't be told from, whose changes together
	// do to the residuals what it does. None are where it does nothing.
	undetermined int = -1
	alike        []int
}

// Undetermined is scaled_inverse's refusal: the parameter, and those it's a
// combination of.
struct Undetermined {
	Error
	parameter int
	alike     []int
}

fn (e Undetermined) msg() string {
	return 'parameter ${e.parameter} is not determined by the data: its column of J is a combination of the others'
}

// msg is the reason, with the iterations taken.
pub fn (e LeastSquaresError) msg() string {
	return 'least squares: ${e.reason} (${e.iterations} iterations, ${e.evaluations} evaluations)'
}

// least_squares minimises ½‖r(θ)‖² from θ0 by Levenberg and Marquardt's
// method as Moré gives it (Lecture Notes in Mathematics 630, 1978), with
// Nielsen's update of the damping:
//
// - each step δ minimises ‖J·δ + r‖² + μ·‖D·δ‖², by Householder QR on the
//   stacked [J; √μ·D] and [−r; 0], so that JᵀJ is never formed;
// - D's entries are each column of J's norm, the largest seen so far, which
//   makes the steps independent of the parameters' scales;
// - a step is taken if the residuals fall, ρ, their fall over the fall the
//   linear model predicted, above zero; then μ ← μ·max(1/3, 1 − (2ρ − 1)³),
//   and otherwise μ ← μ·ν, ν doubling each time;
// - where the model predicts a fall below 1e-10 of Σr², which its rounding
//   can't resolve, ρ is noise, and a step is taken if the gradient test
//   falls, as ρ = 1: near the minimum it falls where Σr² can no longer tell.
//
// θ is returned only where the gradient test holds, max |Jⱼᵀr|/(‖Jⱼ‖·‖r‖)
// ≤ gtol, or r is zero; with (JᵀJ)⁻¹ from J's QR, its columns scaled to
// unit length. A Jacobian whose scaled R has a diagonal entry below 1e-10 of
// its largest has a parameter the data don't determine, and is refused.
//
// With bounds (M13's D13), every θ tried is within them, as Kanzow, Yamashita
// and Fukushima's constrained method has it (J. Comput. Appl. Math. 172,
// 2004): the step minimises the same model within the box, by box_solve. The
// tests leave out a parameter on a bound it would cross, for nothing it can do
// lowers the residuals.
pub fn least_squares(mut problem Residuals, theta0 []f64, m int, params LeastSquaresParams) !LeastSquaresSolution {
	n := theta0.len
	if n == 0 || m < n {
		return ls_fail('it needs at least one parameter, and at least as many residuals (${m}) as parameters (${n})',
			theta0, math.nan(), 0, 0)
	}
	if !(params.gtol > 0.0) || !(params.atol >= 0.0) || params.max_iter < 1 {
		return ls_fail('gtol and max_iter must be positive, and atol not negative', theta0,
			math.nan(), 0, 0)
	}
	for i, v in theta0 {
		if !math.is_finite(v) {
			return ls_fail('θ0[${i}] = ${v} is not finite', theta0, math.nan(), 0, 0)
		}
	}
	bounded := params.lower.len > 0 || params.upper.len > 0
	lower := if params.lower.len > 0 { params.lower } else { []f64{len: n, init: math.inf(-1)} }
	upper := if params.upper.len > 0 { params.upper } else { []f64{len: n, init: math.inf(1)} }
	if lower.len != n || upper.len != n {
		return ls_fail('each parameter needs its bounds, or none does', theta0, math.nan(),
			0, 0)
	}
	for i, v in theta0 {
		if !(lower[i] < upper[i]) || !(v >= lower[i] && v <= upper[i]) {
			return ls_fail('θ0[${i}] = ${v} is not within its bounds, ${lower[i]} to ${upper[i]}',
				theta0, math.nan(), 0, 0)
		}
	}
	mut theta := theta0.clone()
	mut r := []f64{len: m}
	mut j := []f64{len: m * n}
	problem.eval(theta, mut r, mut j) or {
		return ls_fail('at the start: ${err.msg()}', theta, math.nan(), 0, 1)
	}
	if r.any(!math.is_finite(it)) || j.any(!math.is_finite(it)) {
		return ls_fail('at the start, r or J is not finite', theta, math.nan(), 0, 1)
	}
	mut evaluations := 1
	mut ssr := dot(r, r)
	mut d := column_norms(j, m, n)
	mut mu := 1e-3
	mut nu := 2.0
	mut rn := []f64{len: m}
	mut jn := []f64{len: m * n}
	// Why the last θ tried had no residuals, or '' if it had: a failure says so.
	mut no_answer := ''
	for iteration in 0 .. params.max_iter {
		at := held_back(theta, lower, upper, j, r)
		g := gradient_test(j, r, m, n, at)
		if ssr == 0.0 || g <= params.gtol
			|| (params.atol > 0.0 && within_columns(j, r, m, n, at) <= params.atol) {
			// One with nothing to speak of pushing it at its bound isn't held there: it
			// may be one the data don't determine, resting where the steps left it.
			mut pushed := at.clone()
			for k in 0 .. n {
				if at[k] != 0 && push(j, r, n, k) <= math.max(params.gtol * math.sqrt(ssr), params.atol) {
					pushed[k] = 0
				}
			}
			inverse := free_inverse(j, m, n, pushed) or {
				if err is Undetermined {
					return LeastSquaresError{
						reason:       err.msg()
						theta:        theta.clone()
						ssr:          ssr
						iterations:   iteration
						evaluations:  evaluations
						undetermined: err.parameter
						alike:        err.alike
					}
				}
				return err
			}
			return LeastSquaresSolution{
				theta:       theta
				r:           r
				j:           j
				ssr:         ssr
				inverse:     inverse
				at:          pushed
				gradient:    g
				iterations:  iteration
				evaluations: evaluations
			}
		}
		// The step: the least-squares solution of [J; √μ·D]·δ = [−r; 0].
		mut a := []f64{len: (m + n) * n}
		mut b := []f64{len: m + n}
		for i in 0 .. m {
			for k in 0 .. n {
				a[i * n + k] = j[i * n + k]
			}
			b[i] = -r[i]
		}
		for k in 0 .. n {
			a[(m + k) * n + k] = math.sqrt(mu) * d[k]
		}
		delta := if bounded {
			x, _ := box_solve(a, m + n, n, b, []f64{len: n, init: lower[index] - theta[index]},
				[]f64{len: n, init: upper[index] - theta[index]}) or {
				return ls_fail('the step: ${err.msg()}', theta, ssr, iteration, evaluations)
			}
			x
		} else {
			householder_solve(a, m + n, n, b) or {
				return ls_fail('the step: ${err.msg()}', theta, ssr, iteration, evaluations)
			}
		}
		mut tn := []f64{len: n}
		mut small := true
		for k in 0 .. n {
			// θ and what's left to a bound, added up, can round to just past it.
			tn[k] = math.max(lower[k], math.min(upper[k], theta[k] + delta[k]))
			if tn[k] != theta[k] {
				small = false
			}
		}
		if small {
			why := if no_answer != '' {
				'no step from here has an answer, however short: ${no_answer}'
			} else {
				'the steps fell below rounding in θ with the gradient test at ${g}, above gtol: the residuals may be too noisy for gtol, or J wrong'
			}
			return ls_fail(why, theta, ssr, iteration, evaluations)
		}
		// The fall the linear model predicts, ‖r‖² − ‖r + J·δ‖².
		mut predicted := 0.0
		for i in 0 .. m {
			mut jd := 0.0
			for k in 0 .. n {
				jd += j[i * n + k] * delta[k]
			}
			predicted -= jd * (2.0 * r[i] + jd)
		}
		evaluations++
		problem.eval(tn, mut rn, mut jn) or {
			if err is Halt {
				return ls_fail(err.msg(), theta, ssr, iteration, evaluations)
			}
			no_answer = err.msg()
			mu *= nu
			nu *= 2.0
			continue
		}
		if rn.any(!math.is_finite(it)) || jn.any(!math.is_finite(it)) {
			no_answer = 'r or J is not finite'
			mu *= nu
			nu *= 2.0
			continue
		}
		no_answer = ''
		ssr_n := dot(rn, rn)
		// Near the minimum the fall the model predicts is below Σr²'s own
		// rounding, tens of ε of it, and ρ is noise; there a step is judged
		// by the gradient test, which J and r give to full precision,
		// falling. 1e-10 of Σr² leaves a thousandfold margin.
		within := predicted <= 1e-10 * ssr
		rho := if within {
			if gradient_test(jn, rn, m, n, held_back(tn, lower, upper, jn, rn)) < g {
				1.0
			} else {
				-1.0
			}
		} else if predicted > 0.0 {
			(ssr - ssr_n) / predicted
		} else {
			-1.0
		}
		if rho > 0.0 {
			theta = tn.clone()
			r = rn.clone()
			j = jn.clone()
			ssr = ssr_n
			norms := column_norms(j, m, n)
			for k in 0 .. n {
				d[k] = math.max(d[k], norms[k])
			}
			mu *= math.max(1.0 / 3.0, 1.0 - math.pow(2.0 * rho - 1.0, 3))
			nu = 2.0
		} else {
			mu *= nu
			nu *= 2.0
		}
	}
	return ls_fail('the gradient test not met in ${params.max_iter} iterations', theta, ssr,
		params.max_iter, evaluations)
}

fn ls_fail(reason string, theta []f64, ssr f64, iterations int, evaluations int) IError {
	return LeastSquaresError{
		reason:      reason
		theta:       theta.clone()
		ssr:         ssr
		iterations:  iterations
		evaluations: evaluations
	}
}

// column_norms is each column of the m×n matrix j's norm, 1 for a column of
// zeros, which has no scale of its own.
fn column_norms(j []f64, m int, n int) []f64 {
	mut out := []f64{len: n}
	for k in 0 .. n {
		mut s := 0.0
		for i in 0 .. m {
			s += j[i * n + k] * j[i * n + k]
		}
		out[k] = if s > 0.0 { math.sqrt(s) } else { 1.0 }
	}
	return out
}

// held_back is where a bound holds each parameter back: −1 on its lower bound and 1
// on its upper, if ½‖r‖² falls beyond it or is level there, and otherwise 0.
fn held_back(theta []f64, lower []f64, upper []f64, j []f64, r []f64) []int {
	n := theta.len
	mut at := []int{len: n}
	for k in 0 .. n {
		if theta[k] > lower[k] && theta[k] < upper[k] {
			continue
		}
		mut s := 0.0
		for i in 0 .. r.len {
			s += j[i * n + k] * r[i]
		}
		if theta[k] <= lower[k] && s >= 0.0 {
			at[k] = -1
		} else if theta[k] >= upper[k] && s <= 0.0 {
			at[k] = 1
		}
	}
	return at
}

// push is |Jₖᵀr|/‖Jₖ‖, how fast ‖r‖²/2 falls with parameter k over how fast r
// moves with it.
fn push(j []f64, r []f64, n int, k int) f64 {
	mut s, mut size := 0.0, 0.0
	for i, x in r {
		s += j[i * n + k] * x
		size += j[i * n + k] * j[i * n + k]
	}
	return if size > 0.0 { math.abs(s) / math.sqrt(size) } else { 0.0 }
}

// gradient_test is max |Jₖᵀr|/(‖Jₖ‖·‖r‖) over the columns k of the parameters
// no bound holds: the largest cosine between r and a column, 0 at a minimum
// (Moré's gtol test).
fn gradient_test(j []f64, r []f64, m int, n int, at []int) f64 {
	rnorm := math.sqrt(dot(r, r))
	if rnorm == 0.0 {
		return 0.0
	}
	norms := column_norms(j, m, n)
	mut worst := 0.0
	for k in 0 .. n {
		if at[k] != 0 {
			continue
		}
		mut s := 0.0
		for i in 0 .. m {
			s += j[i * n + k] * r[i]
		}
		worst = math.max(worst, math.abs(s) / (norms[k] * rnorm))
	}
	return worst
}

// loose_columns are the columns of the m×n matrix j that at has as 0, and which of
// them they are.
fn loose_columns(j []f64, m int, n int, at []int) ([]f64, []int) {
	mut loose := []int{cap: n}
	for k in 0 .. n {
		if at[k] == 0 {
			loose << k
		}
	}
	mut a := []f64{cap: m * loose.len}
	for i in 0 .. m {
		for k in loose {
			a << j[i * n + k]
		}
	}
	return a, loose
}

// within_columns is the length of r's part in the space of J's columns, those no
// bound holds: ‖Qᵀr‖ over the columns that count, by scaled QR, one that's a
// combination of the others left out.
fn within_columns(j []f64, r []f64, m int, n int, at []int) f64 {
	mut a, loose := loose_columns(j, m, n, at)
	p := loose.len
	scale_columns(mut a, m, p)
	mut b := r.clone()
	householder(mut a, m, p, mut b)
	mut largest := 0.0
	for k in 0 .. p {
		largest = math.max(largest, math.abs(a[k * p + k]))
	}
	mut s := 0.0
	for k in 0 .. p {
		if math.abs(a[k * p + k]) > undetermined_below * largest {
			s += b[k] * b[k]
		}
	}
	return math.sqrt(s)
}

// scale_columns gives each column of the m×n matrix a unit length, but a column of
// zeros, and returns what each was divided by.
fn scale_columns(mut a []f64, m int, n int) []f64 {
	s := column_norms(a, m, n)
	for i in 0 .. m {
		for k in 0 .. n {
			a[i * n + k] /= s[k]
		}
	}
	return s
}

// leverages are, for each residual of a problem with the m×n Jacobian J, n ≤ m
// and of full rank, its leverage hᵢ, the i-th diagonal entry of J·(JᵀJ)⁻¹·Jᵀ, and
// 1 − hᵢ. Where the residuals are errors of one standard deviation, √hᵢ is the
// fitted value's standard error and √(1 − hᵢ) the residual's: 1 − hᵢ is 0 where
// nothing but the residual itself says what its value should be. Each is a sum of
// squares, of eᵢ's parts in J's columns and outside them by QR, so neither loses its
// digits near 0.
pub fn leverages(j []f64, m int, n int) ([]f64, []f64) {
	mut h := []f64{len: m}
	mut left := []f64{len: m}
	mut q := j.clone()
	scale_columns(mut q, m, n)
	for i in 0 .. m {
		mut a := q.clone()
		mut e := []f64{len: m}
		e[i] = 1.0
		householder(mut a, m, n, mut e)
		for k, x in e {
			if k < n {
				h[i] += x * x
			} else {
				left[i] += x * x
			}
		}
	}
	return h, left
}

// box_solve is the x between lo and hi that makes ‖a·x − b‖ least, a m×n of full
// rank and each lo ≤ 0 ≤ hi, and which bound each entry stops at, −1 or 1, or 0
// for neither. It's Stark and Parker's active set method (Computational
// Statistics 10, 1995), from x = 0 with every entry free:
//
// - the entries free are solved for by QR, those stopped staying where they are;
// - where that puts one past its bound, x goes as far as the first bound on the
//   way, which stops its entry, and the rest are solved again;
// - where it doesn't, the entry whose bound holds x back from the most is freed,
//   if there is one, and otherwise x is the answer.
//
// ‖a·x − b‖ falls between one freeing and the next, so no set of stops comes
// twice. If rounding ever made one, it fails rather than go round for ever.
fn box_solve(a []f64, m int, n int, b []f64, lo []f64, hi []f64) !([]f64, []int) {
	mut x := []f64{len: n}
	mut at := []int{len: n}
	norms := column_norms(a, m, n)
	for _ in 0 .. 100 * (n + 1) {
		// Solve for those free, stopping at each bound met on the way.
		for {
			free_a, loose := loose_columns(a, m, n, at)
			if loose.len == 0 {
				break
			}
			mut rhs := b.clone()
			for i in 0 .. m {
				for k in 0 .. n {
					if at[k] != 0 {
						rhs[i] -= a[i * n + k] * x[k]
					}
				}
			}
			z := householder_solve(free_a, m, loose.len, rhs)!
			mut way := 1.0
			mut first := -1
			for c, k in loose {
				bound := if z[c] < lo[k] {
					lo[k]
				} else if z[c] > hi[k] {
					hi[k]
				} else {
					continue
				}
				t := (bound - x[k]) / (z[c] - x[k])
				if first < 0 || t < way {
					way = t
					first = k
				}
			}
			for c, k in loose {
				x[k] += way * (z[c] - x[k])
			}
			if first < 0 {
				break
			}
			c := loose.index(first)
			at[first] = if z[c] < lo[first] { -1 } else { 1 }
			x[first] = if at[first] < 0 { lo[first] } else { hi[first] }
		}
		mut left := b.clone()
		for i in 0 .. m {
			for k in 0 .. n {
				left[i] -= a[i * n + k] * x[k]
			}
		}
		mut most := 0.0
		mut freed := -1
		for k in 0 .. n {
			if at[k] == 0 {
				continue
			}
			mut w := 0.0
			for i in 0 .. m {
				w += a[i * n + k] * left[i]
			}
			// How much ‖a·x − b‖ falls as x leaves its bound for the inside.
			inward := -f64(at[k]) * w / norms[k]
			if inward > most {
				most = inward
				freed = k
			}
		}
		if freed < 0 {
			return x, at
		}
		at[freed] = 0
	}
	return error('which bounds hold it back was not settled')
}

// householder_solve is the least-squares solution of a·x = b, a m×n with
// m ≥ n, by Householder QR: Qᵀ applied to b as R is formed, then R·x = Qᵀb
// by back substitution. It fails where R has a zero on its diagonal.
fn householder_solve(a0 []f64, m int, n int, b0 []f64) ![]f64 {
	mut a := a0.clone()
	mut b := b0.clone()
	householder(mut a, m, n, mut b)
	mut x := []f64{len: n}
	for k := n - 1; k >= 0; k-- {
		mut s := b[k]
		for c in k + 1 .. n {
			s -= a[k * n + c] * x[c]
		}
		if a[k * n + k] == 0.0 {
			return error('R is singular in column ${k}')
		}
		x[k] = s / a[k * n + k]
	}
	return x
}

// householder overwrites a's upper triangle with R from a = Q·R, and b with
// Qᵀ·b.
fn householder(mut a []f64, m int, n int, mut b []f64) {
	for k in 0 .. n {
		mut norm := 0.0
		for i in k .. m {
			norm += a[i * n + k] * a[i * n + k]
		}
		norm = math.sqrt(norm)
		if norm == 0.0 {
			continue
		}
		alpha := if a[k * n + k] > 0.0 { -norm } else { norm }
		// v = a[k..m, k] − α·e₁, kept in place below the diagonal.
		mut v := []f64{len: m - k}
		for i in k .. m {
			v[i - k] = a[i * n + k]
		}
		v[0] -= alpha
		vv := dot(v, v)
		if vv == 0.0 {
			continue
		}
		for c in k .. n {
			mut s := 0.0
			for i in k .. m {
				s += v[i - k] * a[i * n + c]
			}
			f := 2.0 * s / vv
			for i in k .. m {
				a[i * n + c] -= f * v[i - k]
			}
		}
		mut s := 0.0
		for i in k .. m {
			s += v[i - k] * b[i]
		}
		f := 2.0 * s / vv
		for i in k .. m {
			b[i] -= f * v[i - k]
		}
	}
}

// undetermined_below is the diagonal entry of R, over its largest, below which a
// parameter's column counts as a combination of the others'.
const undetermined_below = 1e-10

// free_inverse is (JᵀJ)⁻¹ of the parameters no bound holds, the rest's rows and
// columns zero.
fn free_inverse(j []f64, m int, n int, at []int) ![]f64 {
	a, loose := loose_columns(j, m, n, at)
	p := loose.len
	inner := scaled_inverse(a, m, p) or {
		if err is Undetermined {
			return Undetermined{
				parameter: loose[err.parameter]
				alike:     err.alike.map(loose[it])
			}
		}
		return err
	}
	mut out := []f64{len: n * n}
	for u, k in loose {
		for v, l in loose {
			out[k * n + l] = inner[u * p + v]
		}
	}
	return out
}

// scaled_inverse is (JᵀJ)⁻¹ from the QR of J with its columns scaled to unit
// length, J·S⁻¹ = Q·R: (JᵀJ)⁻¹ = S⁻¹·R⁻¹·R⁻ᵀ·S⁻¹. It refuses a J whose R has a
// diagonal entry below 1e-10 of its largest: that parameter isn't
// determined by the data. The others that make it up are those whose columns,
// each over its length, it has more than a millionth of.
fn scaled_inverse(j []f64, m int, n int) ![]f64 {
	mut a := j.clone()
	s := scale_columns(mut a, m, n)
	mut b := []f64{len: m}
	householder(mut a, m, n, mut b)
	mut largest := 0.0
	for k in 0 .. n {
		largest = math.max(largest, math.abs(a[k * n + k]))
	}
	for k in 0 .. n {
		if !(math.abs(a[k * n + k]) > undetermined_below * largest) {
			mut c := []f64{len: k}
			mut alike := []int{}
			for i := k - 1; i >= 0; i-- {
				mut v := a[i * n + k]
				for q in i + 1 .. k {
					v -= a[i * n + q] * c[q]
				}
				c[i] = v / a[i * n + i]
				if math.abs(c[i]) > 1e-6 {
					alike.prepend(i)
				}
			}
			return Undetermined{
				parameter: k
				alike:     alike
			}
		}
	}
	// R⁻¹, upper triangular, by back substitution on each unit vector.
	mut ri := []f64{len: n * n}
	for c in 0 .. n {
		for k := c; k >= 0; k-- {
			mut v := if k == c { 1.0 } else { 0.0 }
			for q in k + 1 .. c + 1 {
				v -= a[k * n + q] * ri[q * n + c]
			}
			ri[k * n + c] = v / a[k * n + k]
		}
	}
	mut out := []f64{len: n * n}
	for p in 0 .. n {
		for q in 0 .. n {
			mut v := 0.0
			for k in math.max(p, q) .. n {
				v += ri[p * n + k] * ri[q * n + k]
			}
			out[p * n + q] = v / (s[p] * s[q])
		}
	}
	return out
}
