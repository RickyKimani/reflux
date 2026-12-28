module study

import expr
import flowsheet
import math

// The tolerance the solves of a derivative are converged to (D10): a
// difference over a step of 1e-4 of the input is good to about 1e-8 of the
// output's scale then, which an optimiser's gradient needs.
pub const sensitivity_tol = 1e-12

// The step, as a fraction of the input's value: the truncation error of
// the difference over h, h²·f‴/6, and its rounding, ε·f/h, balance near
// ε^(1/3), 1e-4 for ε = 1e-12.
const sensitivity_step = 1e-4

// Source is what a derivative was made from (M13's D11).
pub enum Source {
	exact       // the chain rule over every unit's own exact derivatives
	differences // differences, of a unit alone or of the whole flowsheet
}

// Derivative is an output's derivative with respect to an input at a point
// (D10): its value, or NaN and why there's none.
pub struct Derivative {
pub:
	value  f64
	source Source
	// error is its estimate where it came from differences. An exact one has
	// none: 0.
	error f64
	// note says what was differenced and why, and where it's the derivative of
	// one side alone, a phase just appearing on the other.
	note   string
	reason string
}

// derivatives are the outputs' derivatives at a solved point (D10): for
// each input in turn, for each output, `plan.of` within `plan.to`.
//
// They're exact (M13's D11), from the point's own solution with nothing solved
// again. A unit with no derivatives of its own is differenced alone, and its
// error's estimate carried to the output. Where that can't be done either,
// the whole flowsheet is differenced, as differences says, over a step of 1e-4
// of the input's value.
pub fn derivatives(l flowsheet.Loaded, sol flowsheet.Solution, plan flowsheet.StudyPlan) []Derivative {
	mut steps := []Step{}
	for key in plan.to {
		// The input as this point has it: a study's value where it varies it.
		input := l.input(key.key) or { key }
		steps << Step{
			input: input
			h:     sensitivity_step * math.abs(input.value)
		}
	}
	mut out := []Derivative{}
	for d in derivatives_by(l, sol, plan.of.map(plan.outputs[it].expr), plan.of.map(plan.outputs[it].name),
		steps, 1).by {
		out << d
	}
	return out
}

// Step is an input to differentiate by, and how the whole flowsheet would be
// differenced along it if it had to be.
struct Step {
	input flowsheet.Input
	h     f64
	side  Side = .both
}

// Differentiated is each input's derivatives of every expression, and how many
// solves they took.
struct Differentiated {
	by     [][]Derivative
	solves int
}

// Differenced is every expression's derivative by one input, by differences of
// the whole flowsheet, and how many solves they took.
struct Differenced {
	by     []Derivative
	solves int
}

// derivatives_by are exprs' derivatives by each step's input at a solved point,
// exact where they can be. The inputs that can't are differenced on threads of
// their own, if there are workers for it; each starts from the point's
// solution, so the bits are the same.
fn derivatives_by(l flowsheet.Loaded, sol flowsheet.Solution, exprs []expr.Expr, names []string, steps []Step, workers int) Differentiated {
	by := exact(l, sol, exprs, names, steps.map(it.input))
	mut left := []int{}
	for j, row in by {
		if row.any(it.lacking()) {
			left << j
		}
	}
	if left.len == 0 {
		return Differentiated{by, 0}
	}
	tight := flowsheet.Loaded{
		...l
		params: flowsheet.SolveParams{
			...l.params
			tol: math.min(l.params.tol, sensitivity_tol)
		}
	}
	mut found := []Differenced{}
	if workers > 1 && left.len > 1 {
		mut threads := []thread Differenced{}
		for j in left {
			threads << spawn by_whole(tight, sol, exprs, names, steps[j], by[j])
		}
		found = threads.wait()
	} else {
		found = left.map(by_whole(tight, sol, exprs, names, steps[it], by[it]))
	}
	mut out := by.clone()
	mut solves := 0
	for i, j in left {
		out[j] = found[i].by
		solves += found[i].solves
	}
	return Differentiated{out, solves}
}

// no_value_here is why an output with no value at the point itself has no
// derivative there: its value's reason, not a step's.
fn no_value_here(name string) string {
	return '${name} has no value here'
}

// lacking is a derivative that wasn't found exactly and may be by differences.
fn (d Derivative) lacking() bool {
	return d.reason != '' && !d.reason.ends_with(no_value_here(''))
}

// exact is flowsheet's slopes, by each input each expression's. If one input's
// fail, each is asked for alone, so that the others are kept.
fn exact(l flowsheet.Loaded, sol flowsheet.Solution, exprs []expr.Expr, names []string, inputs []flowsheet.Input) [][]Derivative {
	slopes := l.slopes(sol, inputs, exprs) or {
		if inputs.len == 1 {
			return [missing(exprs.len, err.msg())]
		}
		return inputs.map(exact(l, sol, exprs, names, [it])[0])
	}
	have := exprs.map(has_value(l, sol, it))
	mut out := [][]Derivative{}
	for row in slopes {
		mut ds := []Derivative{}
		for k, s in row {
			if !have[k] {
				ds << missing(1, no_value_here(names[k]))
				continue
			}
			if s.reason != '' {
				ds << missing(1, s.reason)
				continue
			}
			mut notes := s.notes.clone()
			if s.differenced.len > 0 {
				notes << 'differenced alone: ${s.differenced.join(', ')}'
			}
			ds << Derivative{
				value:  s.value
				source: if s.differenced.len > 0 { .differences } else { .exact }
				error:  s.error
				note:   notes.join('; ')
			}
		}
		out << ds
	}
	return out
}

fn has_value(l flowsheet.Loaded, sol flowsheet.Solution, e expr.Expr) bool {
	l.value(e, sol) or { return false }
	return true
}

// by_whole fills in one input's derivatives that couldn't be found exactly, by
// differences of the whole flowsheet.
fn by_whole(l flowsheet.Loaded, sol flowsheet.Solution, exprs []expr.Expr, names []string, step Step, known []Derivative) Differenced {
	mut at := []int{}
	for k, d in known {
		if d.lacking() {
			at << k
		}
	}
	mut out := known.clone()
	if step.h == 0.0 {
		for k in at {
			out[k] = missing(1, '${step.input.key} is 0 here, which gives its step no scale')[0]
		}
		return Differenced{out, 0}
	}
	got := differences(l, sol, at.map(exprs[it]), at.map(names[it]), step.input, step.h, step.side)
	for i, k in at {
		why := 'the whole flowsheet differenced: ${known[k].reason}'
		out[k] = Derivative{
			...got.by[i]
			note: if got.by[i].note == '' { why } else { '${got.by[i].note}; ${why}' }
		}
	}
	return Differenced{out, got.solves}
}

// missing is n derivatives missing, for one reason.
fn missing(n int, reason string) []Derivative {
	return []Derivative{len: n, init: Derivative{
		value:  math.nan()
		source: .differences
		error:  math.nan()
		reason: reason
	}}
}

// Side is where an input's five solves go: about its value, as a study's
// do, or to one side of it, as an optimiser's do where a bound is within the
// step (D13).
enum Side {
	both
	above
	below
}

// differences are the derivatives of exprs, named by names, with respect to
// one input at a solved point, l at the input's value, by differences of the
// whole flowsheet over a step h: M8's, for what has no exact one.
//
// About v, the input is moved to v − h, v − h/2, v, v + h/2 and v + h, and the
// file solved at each from the point's solution, at a tolerance of 1e-12, specs
// and all. With D(s) = (f(v + s) − f(v − s))/(2s), the derivative is
// Richardson's D(h/2) + (D(h/2) − D(h))/3. Its error's estimate is two parts:
// - |D(h/2) − D(h)|, three times D(h/2)'s truncation error, which the
//   extrapolation's is far below;
// - |Δ⁴|/h, from the fourth difference over the five points,
//   f(v − h) − 4f(v − h/2) + 6f(v) − 4f(v + h/2) + f(v + h): its truncation
//   is O(h⁴), so it measures the solves' own noise, about √70 times it, and
//   the extrapolation carries about 1.9 times that noise over h.
// A unit's own tolerance, a PFR's rtol, isn't tightened: its noise shows in
// the second part.
//
// Where a stream's phases change on one side of v and not on the other, the
// differences are the other side's alone (M13's D7), and the note says so: about
// v they'd average the two. Likewise from above where a derivative has a corner
// at v for any other reason, as where two streams are at one pressure: the
// slopes either side of it, over h and over h/2, are as far apart, where a
// smooth one's would be half as far.
//
// To one side, they're v + σ·h·k/4 for k = 0 to 4, σ = ±1, and with D(s) =
// (f(v + σs) − f(v))/(σs):
// - R₁ = 2·D(h/2) − D(h) truncates to −h²·f‴/12, and the derivative,
//   R₂ = 2·D(h/4) − D(h/2), to a quarter of that;
// - so 4/3·|R₁ − R₂| is R₁'s truncation, four times R₂'s, and |Δ⁴|/h the
//   solves' noise as before. R₂ carries about twice R₁'s noise, 10ε/h.
fn differences(l flowsheet.Loaded, sol flowsheet.Solution, exprs []expr.Expr, names []string, input flowsheet.Input, h f64, side Side) Differenced {
	v := input.value
	mut why := []string{len: exprs.len}
	for k, e in exprs {
		if !has_value(l, sol, e) {
			why[k] = no_value_here(names[k])
		}
	}
	steps := match side {
		.both { [v - h, v - 0.5 * h, v, v + 0.5 * h, v + h] }
		.above { [v, v + 0.25 * h, v + 0.5 * h, v + 0.75 * h, v + h] }
		.below { [v, v - 0.25 * h, v - 0.5 * h, v - 0.75 * h, v - h] }
	}
	// f[s][k]: output k at step s.
	mut f := [][]f64{len: 5, init: []f64{len: exprs.len}}
	mut phases := []map[string]string{len: 5}
	mut solves := 0
	for s, x in steps {
		if why.all(it != '') {
			break
		}
		at := l.with([input], [x]) or {
			return Differenced{missing(exprs.len, 'at ${input.key} = ${x}: ${err.msg()}'), solves}
		}
		solves++
		at_x := at.solve_from(flowsheet.Start{
			last: sol
		}) or {
			return Differenced{missing(exprs.len, 'at ${input.key} = ${x}: ${err.msg()}'), solves}
		}
		for name, stream in at_x.streams {
			phases[s][name] = stream.phase_names()
		}
		for k, e in exprs {
			f[s][k] = at.value(e, at_x) or {
				if why[k] == '' {
					why[k] = 'at ${input.key} = ${x}: ${reason_of(err)}'
				}
				math.nan()
			}
		}
	}
	if side == .both {
		below, above := changed(phases[2], phases[0]), changed(phases[2], phases[4])
		if (below.len == 0) != (above.len == 0) {
			one := if above.len == 0 { Side.above } else { Side.below }
			other := if above.len == 0 { 'below' } else { 'above' }
			moved := if above.len == 0 { below } else { above }
			got := differences(l, sol, exprs, names, input, h, one)
			return Differenced{got.by.map(Derivative{
				...it
				note: 'of one side, from ${one}: ${other} it, the phases of ${moved.join(', ')} change'
			}), solves + got.solves}
		}
	}
	mut corners := []int{}
	if side == .both {
		for k in 0 .. exprs.len {
			if why[k] == '' && has_corner(f.map(it[k])) {
				corners << k
			}
		}
	}
	turned := if corners.len > 0 {
		differences(l, sol, corners.map(exprs[it]), corners.map(names[it]), input, h, .above)
	} else {
		Differenced{}
	}
	mut out := []Derivative{}
	for k in 0 .. exprs.len {
		if k in corners {
			out << Derivative{
				...turned.by[corners.index(k)]
				note: 'of one side, from above: ${names[k]} turns a corner here'
			}
			continue
		}
		if why[k] != '' {
			out << missing(1, why[k])
			continue
		}
		noise := f[0][k] - 4.0 * f[1][k] + 6.0 * f[2][k] - 4.0 * f[3][k] + f[4][k]
		if side == .both {
			// Each difference over the steps the doubles actually are.
			wide := (f[4][k] - f[0][k]) / (steps[4] - steps[0])
			narrow := (f[3][k] - f[1][k]) / (steps[3] - steps[1])
			out << Derivative{
				value:  narrow + (narrow - wide) / 3.0
				source: .differences
				error:  math.abs(narrow - wide) + math.abs(noise) / h
			}
			continue
		}
		whole := (f[4][k] - f[0][k]) / (steps[4] - steps[0])
		half := (f[2][k] - f[0][k]) / (steps[2] - steps[0])
		quarter := (f[1][k] - f[0][k]) / (steps[1] - steps[0])
		r1 := 2.0 * half - whole
		r2 := 2.0 * quarter - half
		out << Derivative{
			value:  r2
			source: .differences
			error:  4.0 / 3.0 * math.abs(r1 - r2) + math.abs(noise) / h
		}
	}
	return Differenced{out, solves + turned.solves}
}

// corner is how large a change of slope over a step has to be, as a fraction of
// the value, to be told from the solves' noise.
const corner = 1e-8

// has_corner is whether a value at v − h, v − h/2, v, v + h/2 and v + h turns a
// corner at v.
fn has_corner(f []f64) bool {
	mut size := 0.0
	for x in f {
		size = math.max(size, math.abs(x))
	}
	// Twice the turn over h/2, and the turn over h: the same for a corner.
	near, far := 2.0 * (f[3] - 2.0 * f[2] + f[1]), f[4] - 2.0 * f[2] + f[0]
	return math.abs(near) > corner * size && math.abs(near) > 0.75 * math.abs(far)
}

// changed is the streams whose phases aren't what they were.
fn changed(from map[string]string, to map[string]string) []string {
	mut out := []string{}
	for name, had in from {
		if to[name] != had {
			out << name
		}
	}
	return out
}
