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
	fs  []f64   // F, the rows scaled
	xs  [][]f64 // A⁻¹ times each border column
	y   []f64
}

fn (col &Column) work() Work {
	return Work{
		jac: col.new_jacobian()
		lu:  numeric.new_block_lu(col.sizes) or { panic("a column's sizes are positive") }
		rs:  []f64{len: col.nvar}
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

// step is Newton's step at u, from the residuals and Jacobians in w.
fn (col &Column) step(u []f64, f []f64, g []f64, mut w Work) !([]f64, []f64) {
	n := col.nvar
	nb := col.nb
	// Each of A's rows by its largest entry, F's and B's with it.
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
			w.fs[oj + r] = f[oj + r] * s
			for k in 0 .. nb {
				w.jac.b[k][oj + r] *= s
			}
		}
	}
	// The border's columns too, each by its unknown's size: a duty by
	// itself (href at least), a ratio by itself. Near total reflux a duty
	// is 1e11 W and s 1e-5, and the Schur complement unscaled looks
	// singular.
	mut su := []f64{len: nb}
	for k in 0 .. nb {
		su[k] = if k in col.ratios { u[k] } else { math.max(math.abs(u[k]), col.href) }
		for q in 0 .. n {
			w.jac.b[k][q] *= su[k]
		}
		for r in 0 .. nb {
			w.jac.d[r][k] *= su[k]
		}
	}
	w.lu.factor(w.jac.a)!
	w.lu.solve_into(w.fs, mut w.y)!
	mut du := []f64{len: nb}
	if nb > 0 {
		for k in 0 .. nb {
			w.lu.solve_into(w.jac.b[k], mut w.xs[k])!
		}
		// (D − C·X)·Δu = −G + C·y.
		mut s := []f64{len: nb * nb}
		mut rhs := []f64{len: nb}
		for r in 0 .. nb {
			mut cy := 0.0
			for q in 0 .. n {
				cy += w.jac.c[r][q] * w.y[q]
			}
			rhs[r] = -g[r] + cy
			for k in 0 .. nb {
				mut cx := 0.0
				for q in 0 .. n {
					cx += w.jac.c[r][q] * w.xs[k][q]
				}
				s[r * nb + k] = w.jac.d[r][k] - cx
			}
		}
		du = numeric.lu_factor(s, nb)!.solve(rhs)!
	}
	mut dx := []f64{len: n}
	for q in 0 .. n {
		mut v := -w.y[q]
		for k in 0 .. nb {
			v -= w.xs[k][q] * du[k]
		}
		dx[q] = v
	}
	for k in 0 .. nb {
		du[k] *= su[k]
	}
	return dx, du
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
		dx, du := col.step(u, f, g, mut w) or {
			return SolveError{
				method:    method
				iteration: it
				residual:  worst
				stage:     stage
				row:       row
				reason:    "the step can't be solved: ${err.msg()}"
			}
		}
		// D7's limits: 10 K in T, the whole step scaled; each flow and ratio
		// held to a tenth of itself.
		mut alpha := 1.0
		for q in 0 .. col.nvar {
			if col.is_t(q) && math.abs(dx[q]) > 10.0 {
				alpha = math.min(alpha, 10.0 / math.abs(dx[q]))
			}
		}
		f0 := norm2_of(f, g)
		mut xn := x.clone()
		mut un := u.clone()
		mut taken := false
		for _ in 0 .. 40 {
			for q in 0 .. col.nvar {
				xn[q] = x[q] + alpha * dx[q]
				if !col.is_t(q) {
					xn[q] = math.max(xn[q], 0.1 * x[q])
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
			// Within 1e-6 of every row's terms Newton's step is quadratic, and
			// a residual near its rounding can't judge it (at R = 1e5 a step
			// from 6.2e-11 was halved): the step is taken whole.
			if worst <= 1e-6 || norm2_of(fn_, gn) <= (1.0 - 1e-4 * alpha) * f0 {
				taken = true
				break
			}
			alpha *= 0.5
		}
		if !taken {
			return SolveError{
				method:    method
				iteration: it
				residual:  worst
				stage:     stage
				row:       row
				reason:    "no step along Newton's direction lowers the residual"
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
