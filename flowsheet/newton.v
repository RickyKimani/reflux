module flowsheet

import flash
import math
import numeric
import thermo

// Newton's method on a block's tears and its specs' values together (M13's
// D2, D9 and D10). The units are still calculated one after another, a pass
// at a time; the matrix is their exact derivatives carried through in the same
// order (carry.v). So the system is small, 3 to 8 unknowns for a tear, and
// every phase stays its unit's flash's business.

// newton_steps is the most steps one block is given, newton_halvings how many
// times one is halved, and newton_growth how much larger a step may leave the
// largest residual. A step that goes round a phase's edge can raise it before
// the next one lowers it. newton_stalls is how many steps in a row may leave
// the residual above half the least so far.
const newton_steps = 30
const newton_halvings = 10
const newton_growth = 2.0
const newton_stalls = 6

// newton_block converges a block by Newton's method, and if that fails, as it's
// done without it, from the start (D10): what was found before is still found.
fn (mut s Solver) newton_block(b Block) ! {
	s.begin(b)!
	s.from_start(false) or {
		if s.stopped || is_unit_failure(err) {
			return err
		}
		tried := s.rows.clone()
		s.method = .wegstein
		s.begin(b)!
		s.rows = tried
		s.by_substitution()!
	}
}

// from_start is Newton from a block's first values. Where they're a guess, not
// a neighbour's answer, one pass comes first: an empty tear's derivatives
// say nothing of the loop's.
fn (mut s Solver) from_start(specs bool) ! {
	mut passes := s.params.max_iterations
	if !s.warmed {
		_, worst := s.equations(s.tear_scales(), specs)!
		if worst <= s.params.tol && !s.raised()! {
			s.closed('newton')!
			return
		}
		passes--
	}
	s.by_newton(passes, specs)!
}

// tear_scales is what Newton's unknowns are measured in: the flow entering the
// block, the tear's P and RT.
fn (s Solver) tear_scales() []f64 {
	mut scale := []f64{}
	for name in s.block.tears {
		x := s.streams[name]
		scale << []f64{len: s.nc, init: if s.flow > 0.0 { s.flow } else { 1.0 }}
		scale << x.p
		scale << thermo.r_gas * x.t
	}
	return scale
}

// equations calculates the block once, at its tears and specs' values as they
// stand: how far each tear's variable comes back from where it started, over
// its scale, then each spec's residual. The second value is the largest, each
// tear's measured as every method's is (compare).
fn (mut s Solver) equations(scale []f64, specs bool) !([]f64, f64) {
	s.hold_loops()!
	x := s.tear_values()
	s.pass(s.block)!
	mut f := []f64{cap: x.len + s.block.specs.len}
	mut worst := 0.0
	if x.len > 0 {
		g := s.tear_values()
		mut change := []f64{len: x.len}
		worst = s.compare(x, g, mut change)
		for i in 0 .. x.len {
			f << (g[i] - x[i]) / scale[i]
		}
		// What a closed loop's stream carries is given, not found.
		for t, name in s.block.tears {
			if s.given(name) != none {
				for i in t * (s.nc + 2) .. t * (s.nc + 2) + s.nc {
					f[i] = 0.0
				}
			}
		}
	}
	if specs {
		mut row := []f64{}
		for k in s.block.specs {
			_, _, r := s.residual(k)!
			row << r
			worst = math.max(worst, math.abs(r))
		}
		f << row
		s.spec_rows << row
		s.tell(if x.len > 0 { s.rows.last() } else { []f64{} }, row)
	}
	return f, worst
}

// by_newton converges the block in hand's tears, and with specs meets its
// specs, in this many passes at most, from the values they have. A step is
// halved while a unit refuses it or the residual grows.
fn (mut s Solver) by_newton(passes int, specs bool) ! {
	s.joint = specs
	defer {
		s.joint = false
	}
	b := s.block
	n := s.nc + 2
	nt := b.tears.len * n
	scale := s.tear_scales()
	width := if specs { s.spec_widths(b) } else { []f64{} }
	mut f, mut worst := s.equations(scale, specs)!
	mut used, mut stalled, mut least := 1, 0, norm(f)
	for _ in 0 .. newton_steps {
		if worst <= s.params.tol && !s.raised()! {
			s.closed('newton')!
			return
		}
		// A recycle that holds its own pressure closes at any, so there's no
		// step for it.
		mut again := worst <= s.params.tol
		mut move := []f64{}
		if !again {
			move = s.newton_step(f, scale, width) or {
				if is_unit_failure(err) {
					// A Python unit's jacobian, which no other way of solving puts right.
					return err
				}
				if !s.raised()! {
					return s.newton_stopped("its step can't be found: ${err.msg()}")
				}
				again = true
				[]f64{}
			}
		}
		if again {
			f, worst = s.equations(scale, specs)!
			used++
			least = norm(f)
			continue
		}
		s.iterations++
		x, back := s.x_last.clone(), b.tears.map(s.streams[it])
		easy := s.easy
		v := if specs { b.specs.map(s.values[it]) } else { []f64{} }
		largest_now := norm(f)
		mut step, mut taken, mut why := 1.0, false, ''
		for _ in 0 .. newton_halvings {
			if used >= passes {
				return s.newton_stopped('the tears are still moving')
			}
			used++
			s.easy = easy
			mut to := []f64{len: nt, init: x[index] - step * move[index] * scale[index]}
			for t, name in b.tears {
				// Each begins from the state it last came back in, which is all there
				// is to say what one left with no flow is.
				s.streams[name] = back[t]
			}
			for j, k in b.specs[..width.len] {
				s.hold(k, v[j] - step * move[nt + j] * width[j])
			}
			g, most := s.newton_try(mut to, scale, specs) or {
				if s.stopped {
					return err
				}
				why = err.msg()
				step /= 2.0
				continue
			}
			if norm(g) <= newton_growth * largest_now {
				f, worst, taken = g.clone(), most, true
				break
			}
			why = 'the residual grows from ${largest_now:.2g} to ${norm(g):.2g}'
			step /= 2.0
		}
		if !taken {
			return s.newton_stopped('no part of a step helps: ${why}')
		}
		if norm(f) > 0.5 * least {
			stalled++
		} else {
			stalled = 0
			least = norm(f)
		}
		if stalled >= newton_stalls && worst > s.params.tol {
			return s.newton_stopped('its steps no longer help, at ${norm(f):.2g}')
		}
	}
	return s.newton_stopped('the tears are still moving')
}

// newton_try is the block's equations at tears to, the specs' values set
// already.
fn (mut s Solver) newton_try(mut to []f64, scale []f64, specs bool) !([]f64, f64) {
	if specs {
		s.apply()!
	}
	s.set_tears(to)!
	for t, name in s.block.tears {
		s.streams[name] = at_enthalpy(s.stream_fluid(name), s.streams[name], to[(t + 1) * (s.nc +
			2) - 1])
	}
	return s.equations(scale, specs)!
}

// at_enthalpy is a stream brought to the molar enthalpy it was asked for. A PH
// flash meets it to 1e-10 of RT, off the same way each time, and Newton, whose
// step is right to far more than that, would close on the difference and never
// get past it. So T is put right by the error over the heat capacity.
fn at_enthalpy(fl thermo.Fluid, s Stream, h f64) Stream {
	mut best := s
	for _ in 0 .. 2 {
		off := h - best.h
		if math.abs(off) <= 1e-15 * thermo.r_gas * best.t || best.total() == 0.0 {
			break
		}
		g := state_tangents(fl, best, Tangent{
			n: []f64{len: best.flows.len}
			p: [0.0]
			h: [best.total() * off]
		}) or { break }
		// A pure one that's boiling has one T, and h alone gives its split: a flash
		// at that T is no closer, and is left.
		r := flash.pt(fl.model, best.t + g.t[0], best.p, best.flows) or { break }
		next := of_flash(fl, best.flows, r)
		if !(math.abs(h - next.h) < math.abs(off)) {
			break
		}
		best = next
	}
	return best
}

// newton_step is J⁻¹·f, in the unknowns' scales, J the derivatives of f by the
// tears' variables and the specs' values.
fn (mut s Solver) newton_step(f []f64, scale []f64, width []f64) ![]f64 {
	jac := s.newton_matrix(scale, width)!
	if s.block.loops.len > 0 {
		s.firm = s.firmness(jac, f.len)
	}
	return numeric.lu_factor(jac, f.len)!.solve(f)!
}

// newton_matrix is J, a row for each equation and a column for each unknown.
fn (s Solver) newton_matrix(scale []f64, width []f64) ![]f64 {
	size := scale.len + width.len
	specs := width.len > 0
	mut c := Carry{
		m:      size
		tears:  scale.len
		inputs: if specs { s.spec_inputs(s.block, scale.len, size) } else { []MovingInput{} }
	}
	s.carry_feeds(mut c)!
	s.carry_loops(mut c)!
	s.seed_tears(s.block.tears, 0, mut c)
	s.carry(s.block.units, mut c)!
	rows := s.closing(s.block, 0, specs, mut c)!
	return square(rows, size, 0, scale, width)
}

// hold sets a spec's value, within its bounds.
fn (mut s Solver) hold(k int, v f64) {
	l := s.file or { return }
	s.values[k] = math.max(l.specs[k].lo, math.min(l.specs[k].hi, v))
}

// is_unit_failure is whether a unit's own work failed, a Python class's.
fn is_unit_failure(err IError) bool {
	return err is FlowsheetError && err.kind == .unit_failed
}

fn norm(f []f64) f64 {
	mut most := 0.0
	for x in f {
		most = math.max(most, math.abs(x))
	}
	return most
}

// newton_stopped is why Newton gave up, for whoever goes on from there.
fn (s Solver) newton_stopped(why string) IError {
	return FlowsheetError{
		kind:   .no_convergence
		reason: "Newton's method on ${s.block.units.map(s.sheet.units[it].unit.name).join(', ')}: ${why}"
	}
}
