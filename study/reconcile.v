module study

import flowsheet
import math
import numeric

// confident is the share of plants whose readings, wrong by chance alone, pass
// each of a reconciliation's two tests, and that its intervals hold (M13's D13).
pub const confident = 0.95

// unchecked_below is the 1 − h under which nothing checks a reading: the rest say
// what it should be a thousand times worse than it does itself.
const unchecked_below = 1e-6

// reconcile_atol is how close a reconciliation comes to its least sum of squares,
// in the readings' standard deviations: each input is then within this of its own
// standard error. reconcile_noise is what the solves leave in a residual, over
// how many of its errors a reading is.
const reconcile_atol = 1e-8
const reconcile_noise = 1e-11

// Reconciled is a reconciliation's outcome (M13's D13): the inputs that bring the
// flowsheet nearest its readings, what each reading should have been, and
// whether chance explains the difference; or why there's none. Every number is SI.
pub struct Reconciled {
pub:
	plan  flowsheet.ReconcilePlan
	ok    bool
	error string // why there's no answer, else ''
	// cancelled says the watcher stopped it (M14's D14).
	cancelled bool
	inputs    []Moved
	readings  []Checked // in the file's order
	// sum is the readings' Σ((reconciled − read)/error)², those used; dof its
	// degrees of freedom, the readings used less the inputs no limit holds; and
	// limit what chance alone keeps it under, 95 times in 100. NaN where dof is 0.
	sum   f64
	dof   int
	limit f64
	// each is the most standard errors one reading may be off by chance: 95 times in
	// 100 all of them are within it.
	each        f64
	specs       []f64 // the file's specs' values at the answer
	iterations  int
	evaluations int // solves at points the least squares chose
	solves      int // every solve, any derivative's included
	solution    ?flowsheet.Solution
}

// Moved is an input as reconciled: its value, its standard error and 95% interval
// from the readings' errors, and which limit it's at, −1 its least, 1 its most or 0
// neither. One at a limit has no error, and the rest are found as if it were
// given.
pub struct Moved {
pub:
	value          f64
	standard_error f64
	lower          f64
	upper          f64
	at             int
}

// Checked is a reading as reconciled.
pub struct Checked {
pub:
	// value is what it should have read, and standard_error that value's own. why
	// says why there's none, for one left out alone.
	value          f64
	standard_error f64
	why            string
	// check is how much the other readings say of this one, from 0, nothing, to 1:
	// the part of an error in it that shows as a difference. off is that
	// difference, reconciled less read, in its own standard errors: NaN where
	// nothing checks it.
	check f64
	off   f64
	// suspect says it's the furthest off, past what chance explains. More than one is
	// where the readings can't tell which.
	suspect bool
}

// agree is whether the readings pass both tests: the sum of squares under its
// limit, and none of them suspect.
pub fn (r Reconciled) agree() bool {
	return r.ok && !(r.sum > r.limit) && !r.readings.any(it.suspect)
}

// ReconcileParams are a reconciliation's options.
@[params]
pub struct ReconcileParams {
pub:
	max_iter int     = 100
	watch    Watcher = Unwatched{}
}

// Plant is a flowsheet as the least squares' problem: the inputs θ to each used
// reading's (model − read)/error, and its derivatives. Each evaluation is a
// converged solve at 1e-12, specs and all, started from the last.
struct Plant {
	l    flowsheet.Loaded
	plan flowsheet.ReconcilePlan
	used []int
mut:
	here        ?flowsheet.Solution
	at          flowsheet.Loaded
	solves      int
	evaluations int
	watch       Watcher = Unwatched{}
}

fn (mut p Plant) eval(theta []f64, mut r []f64, mut j []f64) ! {
	at := p.l.with(p.plan.vary.map(it.input), theta)!
	p.solves++
	p.evaluations++
	sol := p.solve(at) or { return if was_cancelled(err) { IError(numeric.Halt{}) } else { err } }
	for i, k in p.used {
		q := p.plan.readings[k]
		r[i] = (at.value(q.expr, sol) or { return error(p.no_value(k, err)) } - q.value) / q.error
	}
	slopes := p.slopes(at, sol, theta, p.used)!
	for i, k in p.used {
		for c in 0 .. theta.len {
			j[i * theta.len + c] = slopes[c][i] / p.plan.readings[k].error
		}
	}
	p.here, p.at = sol, at
}

// solve solves the flowsheet, from the last solution if there's one.
fn (mut p Plant) solve(at flowsheet.Loaded) !flowsheet.Solution {
	mut by := flowsheet.stopping(mut p.watch)
	if last := p.here {
		return at.solve_from_watched(flowsheet.Start{
			last: last
		}, mut by)
	}
	return at.solve_watched(mut by)
}

// no_value is why a reading has no value, naming it once: a variable's reason does.
fn (p Plant) no_value(k int, err IError) string {
	reason := reason_of(err)
	return if reason.starts_with(p.plan.readings[k].expr.plain()) {
		reason
	} else {
		'${p.label(k)}: ${reason}'
	}
}

// slopes are the derivatives of some of the readings at a solution, by each input
// in turn.
fn (mut p Plant) slopes(at flowsheet.Loaded, sol flowsheet.Solution, theta []f64, which []int) ![][]f64 {
	mut steps := []Step{}
	for k, v in p.plan.vary {
		h, side := step_of(theta[k], v.least, v.most)
		steps << Step{at.input(v.input.key)!, h, side}
	}
	found := derivatives_by(at, sol, which.map(p.plan.readings[it].expr), which.map(p.label(it)),
		steps, 1)
	p.solves += found.solves
	mut out := [][]f64{}
	for k, row in found.by {
		for d in row {
			if d.reason != '' {
				return error('how the readings move with ${p.plan.vary[k].input.key}: ${d.reason}')
			}
		}
		out << row.map(it.value)
	}
	return out
}

// label names a reading: its expression, and its place in the list where another
// instrument reads the same.
fn (p Plant) label(k int) string {
	return reading_name(p.plan, k)
}

fn reading_name(plan flowsheet.ReconcilePlan, k int) string {
	name := plan.readings[k].expr.plain()
	same := plan.readings.filter(it.expr.plain() == name).len
	return if same > 1 { '${name} (reading ${k + 1})' } else { name }
}

// reconcile runs one of the file's reconciliations (M13's D13): the inputs that
// make Σ((flowsheet − read)/error)² least, by numeric.least_squares from the
// file's values, within their limits. Then, with J the readings' derivatives over
// their errors at the answer and C = (JᵀJ)⁻¹:
//
// - the readings' errors being known, C is the inputs' covariance itself;
// - by chance alone the sum of squares is χ² with as many degrees of freedom as
//   there are readings used beyond the inputs;
// - a reading's difference has a variance of 1 − hᵢ of its error's, hᵢ its
//   leverage, and one left out, which had no say in the answer, 1 + hᵢ;
// - n of them are each held to the normal limit that all n keep within 95 times in
//   100 if they were independent, 1 − 0.95^(1/n) (Mah and Tamhane, AIChE J. 28,
//   1982), which is a little cautious, for they aren't.
//
// All of it takes the flowsheet as straight over the readings' errors, as a fit's
// intervals do.
pub fn reconcile(l flowsheet.Loaded, plan flowsheet.ReconcilePlan, params ReconcileParams) Reconciled {
	r := reconciled(l, plan, params)
	mut w := params.watch
	if !r.ok && w.stop() {
		return Reconciled{
			...r
			error:     'cancelled'
			cancelled: true
		}
	}
	return r
}

// reconciled is reconcile's work: stopped, it fails, and reconcile says why.
fn reconciled(l flowsheet.Loaded, plan flowsheet.ReconcilePlan, params ReconcileParams) Reconciled {
	mut p := Plant{
		l:     flowsheet.Loaded{
			...l
			params: flowsheet.SolveParams{
				...l.params
				tol: math.min(l.params.tol, sensitivity_tol)
			}
		}
		plan:  plan
		used:  []int{len: plan.readings.len, init: index}.filter(plan.readings[it].used)
		at:    l
		watch: params.watch
	}
	n, m := plan.vary.len, p.used.len
	if m < n {
		return p.failed("${counted(m, 'reading')} in use can't say what ${counted(n, 'input')} should be: there must be at least as many")
	}
	mut largest := 0.0
	for k in p.used {
		largest = math.max(largest, math.abs(plan.readings[k].value) / plan.readings[k].error)
	}
	s := numeric.least_squares(mut p, plan.vary.map(it.input.value), m,
		atol:     reconcile_atol + reconcile_noise * largest
		max_iter: params.max_iter
		lower:    plan.vary.map(it.least)
		upper:    plan.vary.map(it.most)
	) or {
		if err is numeric.LeastSquaresError {
			return p.failed(p.unsettled(err))
		}
		return p.failed(err.msg())
	}
	return p.judged(s) or { return p.failed(err.msg()) }
}

// judged is the least squares' answer with its errors and its tests.
fn (mut p Plant) judged(s numeric.LeastSquaresSolution) !Reconciled {
	plan := p.plan
	n, m := plan.vary.len, p.used.len
	sol := p.here or { return error('no solution at the answer') }
	normal := math.sqrt(numeric.chi_squared_quantile(confident, 1.0)!)
	mut inputs := []Moved{}
	for k in 0 .. n {
		if s.at[k] != 0 {
			inputs << Moved{s.theta[k], math.nan(), math.nan(), math.nan(), s.at[k]}
			continue
		}
		se := math.sqrt(s.inverse[k * n + k])
		inputs << Moved{s.theta[k], se, s.theta[k] - normal * se, s.theta[k] + normal * se, 0}
	}
	// The leverages, by the inputs no limit holds.
	loose := []int{len: n, init: index}.filter(s.at[it] == 0)
	mut j := []f64{cap: m * loose.len}
	for i in 0 .. m {
		for k in loose {
			j << s.j[i * n + k]
		}
	}
	h, left := numeric.leverages(j, m, loose.len)
	mut readings := []Checked{len: plan.readings.len}
	mut tested := []int{}
	for i, k in p.used {
		q := plan.readings[k]
		checked := left[i] > unchecked_below
		if checked {
			tested << k
		}
		readings[k] = Checked{
			value:          p.at.value(q.expr, sol)!
			standard_error: q.error * math.sqrt(h[i])
			check:          left[i]
			off:            if checked { s.r[i] / math.sqrt(left[i]) } else { math.nan() }
		}
	}
	for k, q in plan.readings {
		if !q.used {
			readings[k] = p.left_out(k, s, sol)
		}
	}
	dof := m - loose.len
	limit := if dof > 0 { numeric.chi_squared_quantile(confident, f64(dof))! } else { math.nan() }
	each := if tested.len > 0 {
		math.sqrt(numeric.chi_squared_quantile(math.pow(confident, 1.0 / f64(tested.len)), 1.0)!)
	} else {
		math.nan()
	}
	mut worst := 0.0
	for k in tested {
		worst = math.max(worst, math.abs(readings[k].off))
	}
	if worst > each {
		for k in tested {
			// Within a part in a million of the worst is level with it: where one
			// balance alone checks several readings, all are.
			if math.abs(readings[k].off) >= worst * (1.0 - 1e-6) {
				readings[k] = Checked{
					...readings[k]
					suspect: true
				}
			}
		}
	}
	return Reconciled{
		plan:        plan
		ok:          true
		inputs:      inputs
		readings:    readings
		sum:         s.ssr
		dof:         dof
		limit:       limit
		each:        each
		specs:       sol.specs.map(it.value)
		iterations:  s.iterations
		evaluations: p.evaluations
		solves:      p.solves
		solution:    sol
	}
}

// left_out is what a reading left out should have read, by the answer the others
// gave: its difference has both its own error and the answer's.
fn (mut p Plant) left_out(k int, s numeric.LeastSquaresSolution, sol flowsheet.Solution) Checked {
	q := p.plan.readings[k]
	value := p.at.value(q.expr, sol) or {
		return Checked{math.nan(), math.nan(), reason_of(err), math.nan(), math.nan(), false}
	}
	slopes := p.slopes(p.at, sol, s.theta, [k]) or {
		return Checked{value, math.nan(), err.msg(), math.nan(), math.nan(), false}
	}
	n := s.theta.len
	mut h := 0.0
	for a in 0 .. n {
		for b in 0 .. n {
			h += slopes[a][0] * s.inverse[a * n + b] * slopes[b][0]
		}
	}
	se := math.sqrt(math.max(h, 0.0))
	return Checked{
		value:          value
		standard_error: se
		check:          1.0
		off:            (value - q.value) / math.sqrt(q.error * q.error + se * se)
	}
}

// unsettled is the least squares' failure in the reconciliation's words: inputs
// the readings don't settle, by name.
fn (p Plant) unsettled(e numeric.LeastSquaresError) string {
	if e.undetermined < 0 {
		return e.reason
	}
	key := p.plan.vary[e.undetermined].input.key
	if e.alike.len == 0 {
		return "no reading in use depends on ${key}: add one that does, or don't let it move"
	}
	mut keys := e.alike.map(p.plan.vary[it].input.key)
	keys << key
	return "the readings can't tell ${listed(keys)} apart: moving them together leaves every reading in use as it is. Add a reading that tells them apart, or let one fewer move"
}

// counted is a number of things, "1 reading" or "3 readings".
fn counted(n int, what string) string {
	return if n == 1 { '1 ${what}' } else { '${n} ${what}s' }
}

// listed is names as a sentence has them, "a, b and c".
fn listed(names []string) string {
	return if names.len < 2 {
		names.join('')
	} else {
		'${names[..names.len - 1].join(', ')} and ${names.last()}'
	}
}

// failed is a reconciliation with no answer, and why.
fn (p Plant) failed(reason string) Reconciled {
	return Reconciled{
		plan:        p.plan
		error:       reason
		sum:         math.nan()
		limit:       math.nan()
		each:        math.nan()
		evaluations: p.evaluations
		solves:      p.solves
	}
}
