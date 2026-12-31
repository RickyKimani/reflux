module columns

import math
import numeric

// Naphtali and Sandholm's method (D5, D7): Newton's on every equation at
// once, the stages' rows and the specs', each step through the block LU.
//
// The system is bordered (D6 as amended in step 4): A, the stages' rows in
// the stages' variables, is block tridiagonal; B is the stages' rows in the
// border's unknowns (the duties, a condenser's s); C and D are the
// border's rows (a total condenser's energy balance, the specs) in each. A
// step solves
//
//     A·Δx + B·Δu = −F,   C·Δx + D·Δu = −G
//
// by the Schur complement: X = A⁻¹B and y = A⁻¹F from A's one
// factorisation, then (D − C·X)·Δu = −G + C·y, a system of the specs' size,
// and Δx = −y − X·Δu. A's rows are each scaled by its largest entry, F's
// and B's with them (D6 as amended in step 4), so that a trace's rows don't
// make the block LU's pivot test call A singular: a trace's E row has its
// 1/lᵢ, and once the columns were scaled by their flows (step 0's way, for
// its dense LU), its M row was as small as its flow in every entry. A
// depropanizer's distillate with 1e-20 mol/s of n-decane had a pivot of
// 5.5e-22 against 1.2 in the condenser's block that way; with the rows
// equilibrated, the columns' scaling changed no test, and went.
//
// Each step is held to 10 K in every T, by scaling it whole, and each flow
// (and s) on its own to a tenth of its value; then a backtracking line
// search on |(F, G)|₂, until every row is within 1e-6 of its terms' size,
// where the step is taken whole. It's converged when every row of F and G
// is within tol of its terms' size (row_scales), and then D9's check must
// pass.

// NewtonParams are Naphtali–Sandholm's options.
@[params]
pub struct NewtonParams {
pub:
	tol            f64 = 1e-12
	max_iterations int = 50
}

// Solution is a column's answer, shown right by D9's check.
pub struct Solution {
pub:
	x          []f64 // the stages' variables, columns/stage.v's layout
	u          []f64 // the border: the duties, a condenser's s
	method     string
	iterations int
	norms      []f64 // the worst row over its scale at each iteration's start, and at the end
	steps      []f64 // each step's length, 1 for a full Newton step
	t_moves    []f64 // each step's largest change in a T, K: D7 holds it to 10
	checked    Checked
	products   []Product
	// inside-out's outer and inner iterations, if it gave the start; why it
	// didn't, if Naphtali–Sandholm ran from D8's start after it
	outer    int
	inner    int
	fallback string
}

// SolveError is a column not solved, with how far the solver got: the
// method, the iteration, and the worst row's size and where.
pub struct SolveError {
	Error
pub:
	method    string
	iteration int
	residual  f64
	stage     int    // 1-based; 0 for a spec
	row       string // M, E, H or spec
	reason    string
}

// msg says how far it got.
pub fn (e SolveError) msg() string {
	at := if e.stage == 0 { 'a spec' } else { "stage ${e.stage}'s ${e.row} row" }
	return '${e.method}: ${e.reason} after ${e.iteration} iterations, the worst residual ${e.residual:.3e} in ${at}'
}

// Work is what an iteration needs, made once.
struct Work {
mut:
	jac ColumnJacobian
	lu  numeric.BlockLU
	rs  []f64   // each row's: 1 over its largest entry, the columns scaled
	cs  []f64   // each column's scale: a flow's its value, by up, and a T's 1
	up  []f64   // each component's, for derivatives (tangents.v); none for a step
	fs  []f64   // F, the rows scaled
	xs  [][]f64 // A⁻¹ times each border column
	y   []f64
	su  []f64       // each border unknown's scale
	s   ?numeric.LU // the Schur complement, D − C·X
}

fn (col &Column) work() Work {
	return Work{
		jac: col.new_jacobian()
		lu:  numeric.new_block_lu(col.sizes) or { panic("a column's sizes are positive") }
		rs:  []f64{len: col.nvar}
		cs:  []f64{len: col.nvar}
		fs:  []f64{len: col.nvar}
		xs:  [][]f64{len: col.nb, init: []f64{len: col.nvar}}
		y:   []f64{len: col.nvar}
	}
}

// is_t is whether variable q is a stage's T.
fn (col &Column) is_t(q int) bool {
	for j in 0 .. col.n {
		if q == col.t_at(j) {
			return true
		}
	}
	return false
}

// row_scales is the size of each row's terms, F's and G's, which its
// rounding is in proportion to: a stage's M and H rows (and a total
// condenser's scale row) the flows through it over the feeds', its E rows
// 1, a total condenser's energy balance its stage's, a spec its larger
// side over its scale; each 1 at least. Near total reflux the flows are
// 5e4 times the feeds', and so is their rows' rounding.
fn (col &Column) row_scales(x []f64, u []f64) ([]f64, []f64) {
	mut fs := []f64{len: col.nvar, init: 1.0}
	mut through := []f64{len: col.n}
	for j in 0 .. col.n {
		mut t := sum(col.feed[j])
		for k in 0 .. col.c {
			t += x[col.l_at(j, k)] + x[col.v_at(j, k)]
			if j > 0 {
				t += x[col.l_at(j - 1, k)]
			}
			if j < col.n - 1 {
				t += x[col.v_at(j + 1, k)]
			}
		}
		through[j] = math.max(1.0, t / col.fref)
		o := col.offsets[j]
		for r in 0 .. col.c {
			fs[o + r] = through[j]
		}
		for r in 2 * col.c .. col.sizes[j] {
			fs[o + r] = through[j]
		}
		// An E row's logs of flows so small they're denormal (the sweep's
		// 72-stage stripper: 1e-316 mol/s of ethylene at its bottom) are
		// rounded to 5e-324 of the flow, not ε of itself.
		for k in 0 .. col.c {
			fs[o + col.c + k] = log_rounding(x[col.v_at(j, k)], x[col.l_at(j, k)])
		}
	}
	mut gs := []f64{}
	if col.config.condenser == .total {
		gs << through[0]
	}
	gs << col.spec_sizes(x, u)
	return fs, gs
}

// where_worst names the row of (F, G) largest over its scale, and that
// size.
fn (col &Column) where_worst(f []f64, g []f64, fs []f64, gs []f64) (f64, int, string) {
	mut worst := 0.0
	mut stage := 0
	mut row := 'spec'
	for j in 0 .. col.n {
		for r in 0 .. col.sizes[j] {
			v := math.abs(f[col.offsets[j] + r]) / fs[col.offsets[j] + r]
			if v > worst {
				worst = v
				stage = j + 1
				row = if r < col.c {
					'M'
				} else if r < 2 * col.c {
					'E'
				} else if col.incipient(j) {
					'scale'
				} else {
					'H'
				}
			}
		}
	}
	total := col.config.condenser == .total
	for k, gv in g {
		v := math.abs(gv) / gs[k]
		if v > worst {
			worst = v
			stage = if total && k == 0 { 1 } else { 0 }
			row = if total && k == 0 { 'H' } else { 'spec' }
		}
	}
	return worst, stage, row
}

// log_rounding is the rounding of ln v − ln l over ε's, at least 1: a
// denormal flow has its last bit at 5e-324, so its log is rounded to
// 5e-324/v, more than ε below 2.2e-308.
pub fn log_rounding(v f64, l f64) f64 {
	m := math.min(v, l)
	// Divided in this order: ε·m would itself be denormal, and round to 0.
	return math.max(1.0, (4.9406564584124654e-324 / m) / 2.220446049250313e-16)
}

fn norm2_of(f []f64, g []f64) f64 {
	mut s := 0.0
	for v in f {
		s += v * v
	}
	for v in g {
		s += v * v
	}
	return math.sqrt(s)
}

// step is Newton's step at (x, u), from the residuals and Jacobians in w,
// which it scales in place. Scaled, each flow's column of A and C is
// multiplied by the flow, so that the step is solved for each flow relative
// to itself: unscaled, its rounding is relative to the largest flows, and a
// trace's step (5.7e-42 mol/s given 1.4e-26 in the sweep's case 53) can be
// 1e15 times the trace, which its E row's logarithm can't follow, so that
// no step along it lowers the residual. Newton takes the scaled step first,
// and the step unscaled only where the scaled one can't be solved or no
// step along it lowers the residual: the deethanizer of the two-column
// golden, from D8's start, has its reboiler's methane at 1e-10 mol/s, a
// block singular to the scaled step's working precision, and the unscaled
// step goes through.
fn (col &Column) step(x []f64, u []f64, f []f64, g []f64, scaled bool, mut w Work) !([]f64, []f64) {
	col.factor(x, u, scaled, mut w)!
	return col.solve_step(f, g, mut w)!
}

// factor scales the Jacobian in w in place and factorises it, for steps from
// (x, u) by solve_step.
fn (col &Column) factor(x []f64, u []f64, scaled bool, mut w Work) ! {
	n := col.nvar
	nb := col.nb
	for q in 0 .. n {
		w.cs[q] = if !scaled || col.is_t(q) { 1.0 } else { x[q] }
	}
	for k, by in w.up {
		for j in 0 .. col.n {
			w.cs[col.v_at(j, k)] *= by
			w.cs[col.l_at(j, k)] *= by
		}
	}
	for j in 0 .. col.n {
		if !scaled {
			break
		}
		sj := col.sizes[j]
		oj := col.offsets[j]
		for r in 0 .. sj {
			for q in 0 .. sj {
				w.jac.a.diag[j][r * sj + q] *= w.cs[oj + q]
			}
			if j > 0 {
				sp := col.sizes[j - 1]
				op := col.offsets[j - 1]
				for q in 0 .. sp {
					w.jac.a.lower[j][r * sp + q] *= w.cs[op + q]
				}
			}
			if j < col.n - 1 {
				sn := col.sizes[j + 1]
				on := col.offsets[j + 1]
				for q in 0 .. sn {
					w.jac.a.upper[j][r * sn + q] *= w.cs[on + q]
				}
			}
		}
	}
	for r in 0 .. nb {
		for q in 0 .. n {
			w.jac.c[r][q] *= w.cs[q]
		}
	}
	// Each of A's rows by its largest entry, B's with it, and F's.
	for j in 0 .. col.n {
		sj := col.sizes[j]
		oj := col.offsets[j]
		for r in 0 .. sj {
			mut big := 0.0
			for q in 0 .. sj {
				big = math.max(big, math.abs(w.jac.a.diag[j][r * sj + q]))
			}
			if j > 0 {
				sp := col.sizes[j - 1]
				for q in 0 .. sp {
					big = math.max(big, math.abs(w.jac.a.lower[j][r * sp + q]))
				}
			}
			if j < col.n - 1 {
				sn := col.sizes[j + 1]
				for q in 0 .. sn {
					big = math.max(big, math.abs(w.jac.a.upper[j][r * sn + q]))
				}
			}
			s := if big > 0.0 { 1.0 / big } else { 1.0 }
			w.rs[oj + r] = s
			for q in 0 .. sj {
				w.jac.a.diag[j][r * sj + q] *= s
			}
			if j > 0 {
				sp := col.sizes[j - 1]
				for q in 0 .. sp {
					w.jac.a.lower[j][r * sp + q] *= s
				}
			}
			if j < col.n - 1 {
				sn := col.sizes[j + 1]
				for q in 0 .. sn {
					w.jac.a.upper[j][r * sn + q] *= s
				}
			}
			for k in 0 .. nb {
				w.jac.b[k][oj + r] *= s
			}
		}
	}
	// The border's columns too, each by its unknown's size: a duty by
	// itself (href at least), a ratio by itself. Near total reflux a duty
	// is 1e11 W and s 1e-5, and the Schur complement unscaled looks
	// singular.
	w.su = []f64{len: nb}
	for k in 0 .. nb {
		w.su[k] = if k in col.ratios { u[k] } else { math.max(math.abs(u[k]), col.href) }
		for q in 0 .. n {
			w.jac.b[k][q] *= w.su[k]
		}
		for r in 0 .. nb {
			w.jac.d[r][k] *= w.su[k]
		}
	}
	w.lu.factor(w.jac.a)!
	if nb == 0 {
		return
	}
	for k in 0 .. nb {
		w.lu.solve_into(w.jac.b[k], mut w.xs[k])!
	}
	mut s := []f64{len: nb * nb}
	for r in 0 .. nb {
		for k in 0 .. nb {
			mut cx := 0.0
			for q in 0 .. n {
				cx += w.jac.c[r][q] * w.xs[k][q]
			}
			s[r * nb + k] = w.jac.d[r][k] - cx
		}
	}
	w.s = numeric.lu_factor(s, nb)!
}

// solve_step is the step for the rows (F, G), from the factors in w.
fn (col &Column) solve_step(f []f64, g []f64, mut w Work) !([]f64, []f64) {
	n := col.nvar
	nb := col.nb
	for q in 0 .. n {
		w.fs[q] = f[q] * w.rs[q]
	}
	w.lu.solve_into(w.fs, mut w.y)!
	mut du := []f64{len: nb}
	if schur := w.s {
		// (D − C·X)·Δu = −G + C·y.
		mut rhs := []f64{len: nb}
		for r in 0 .. nb {
			mut cy := 0.0
			for q in 0 .. n {
				cy += w.jac.c[r][q] * w.y[q]
			}
			rhs[r] = -g[r] + cy
		}
		du = schur.solve(rhs)!
	}
	mut dx := []f64{len: n}
	for q in 0 .. n {
		mut v := -w.y[q]
		for k in 0 .. nb {
			v -= w.xs[k][q] * du[k]
		}
		dx[q] = v * w.cs[q]
	}
	for k in 0 .. nb {
		du[k] *= w.su[k]
	}
	return dx, du
}

// line_search takes the longest of 1, 1/2, 1/4, … of the step (dx, du)
// from (x, u) that lowers |(F, G)| from f0 enough, within D7's limits: 10 K
// in T, the whole step scaled; each flow and ratio held to a tenth of
// itself. It returns the new point, the step's length, and whether one was
// found.
fn (col &Column) line_search(x []f64, u []f64, dx []f64, du []f64, f0 f64, worst f64) ([]f64, []f64, f64, bool) {
	mut alpha := 1.0
	for q in 0 .. col.nvar {
		if col.is_t(q) && math.abs(dx[q]) > 10.0 {
			alpha = math.min(alpha, 10.0 / math.abs(dx[q]))
		}
	}
	mut xn := x.clone()
	mut un := u.clone()
	for _ in 0 .. 40 {
		for q in 0 .. col.nvar {
			xn[q] = x[q] + alpha * dx[q]
			if !col.is_t(q) && xn[q] < 0.1 * x[q] {
				// A flow the step takes below a tenth of itself falls to a
				// tenth times e^(r + 0.9), r = α·dx/x the step in its log to
				// first order, but never below a hundredth (D7 as amended in
				// step 12): continuous with the step at a tenth, and two
				// flows' logs keep their steps' difference, so that a trace
				// in a long pinch, both its phases' flows asked to vanish,
				// keeps its E row's correction (the sweep's 72-stage
				// stripper, whose ethylene fell a tenth an iteration in both
				// phases at once, its E row stuck at 8.9e-8). Unbounded, the
				// two-column golden's deethanizer lost its reboiler's methane
				// in one step, from D8's start, and couldn't bring it back.
				xn[q] = x[q] * math.max(0.01, 0.1 * math.exp(alpha * dx[q] / x[q] + 0.9))
			}
		}
		for k in 0 .. col.nb {
			un[k] = u[k] + alpha * du[k]
			if k in col.ratios {
				un[k] = math.max(un[k], 0.1 * u[k])
			}
		}
		fn_, gn := col.rows(xn, un) or {
			alpha *= 0.5
			continue
		}
		// Within 1e-6 of every row's terms Newton's step is quadratic, and a
		// residual near its rounding can't judge it (at R = 1e5 a step from
		// 6.2e-11 was halved): the step is taken whole.
		if worst <= 1e-6 || norm2_of(fn_, gn) <= (1.0 - 1e-4 * alpha) * f0 {
			return xn, un, alpha, true
		}
		alpha *= 0.5
	}
	return xn, un, alpha, false
}

// newton solves the column by Naphtali and Sandholm's method from (x0, u0).
pub fn (col &Column) newton(x0 []f64, u0 []f64, params NewtonParams) !Solution {
	method := 'Naphtali–Sandholm'
	mut x := x0.clone()
	mut u := u0.clone()
	mut w := col.work()
	mut norms := []f64{}
	mut steps := []f64{}
	mut t_moves := []f64{}
	for it in 0 .. params.max_iterations + 1 {
		f, g := col.jacobian(x, u, mut w.jac) or {
			return SolveError{
				method:    method
				iteration: it
				residual:  math.inf(1)
				reason:    "the equations can't be evaluated: ${err.msg()}"
			}
		}
		fs, gs := col.row_scales(x, u)
		worst, stage, row := col.where_worst(f, g, fs, gs)
		norms << worst
		if worst <= params.tol {
			checked := col.check(x, u)!
			return Solution{
				x:          x
				u:          u
				method:     method
				iterations: it
				norms:      norms
				steps:      steps
				t_moves:    t_moves
				checked:    checked
				products:   col.products(x, u)
			}
		}
		if it == params.max_iterations {
			return SolveError{
				method:    method
				iteration: it
				residual:  worst
				stage:     stage
				row:       row
				reason:    'no convergence'
			}
		}
		f0 := norm2_of(f, g)
		mut xn := x.clone()
		mut un := u.clone()
		mut alpha := 0.0
		mut taken := false
		mut why := ''
		// The step scaled, then unscaled (step's comment). Each scales A and
		// C in place, so the second makes them again.
		for scaled in [true, false] {
			if !scaled {
				col.jacobian(x, u, mut w.jac) or {
					why = "the equations can't be evaluated: ${err.msg()}"
					break
				}
			}
			dx, du := col.step(x, u, f, g, scaled, mut w) or {
				why = "the step can't be solved: ${err.msg()}"
				continue
			}
			xn, un, alpha, taken = col.line_search(x, u, dx, du, f0, worst)
			if taken {
				break
			}
			why = "no step along Newton's direction lowers the residual"
		}
		if !taken {
			return SolveError{
				method:    method
				iteration: it
				residual:  worst
				stage:     stage
				row:       row
				reason:    why
			}
		}
		steps << alpha
		mut moved := 0.0
		for j in 0 .. col.n {
			moved = math.max(moved, math.abs(xn[col.t_at(j)] - x[col.t_at(j)]))
		}
		t_moves << moved
		x = xn.clone()
		u = un.clone()
	}
	return error('unreachable')
}
