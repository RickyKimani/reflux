module columns

import math
import quantity

// Continuation in the stages (step 12): a column that neither inside-out
// nor Naphtali–Sandholm from D8's start solves is solved with fewer stages
// first, each run of stages between two that something enters, leaves or
// heats halved, and its answer stretched back to the column's stages, each
// added stage a copy of the shorter profile's stage that differs least from
// its neighbour. That's where a long column is pinched, its stages alike,
// and where stages added change least: the sweep's long columns (60 to 80
// stages) pinch for most of their length, and from D8's linear start
// neither method finds the pinch. The shorter column is solved the same
// way, so it may be shorter again, down to its fixed stages.

// fixed_stages are a config's stages, 1-based, that can't move: the top and
// the bottom, and every stage a feed enters, a draw leaves or a heater
// heats.
fn fixed_stages(config Config) []int {
	mut out := [1, config.stages]
	for f in config.feeds {
		out << f.stage
	}
	for d in config.draws {
		out << d.stage
	}
	for h in config.heaters {
		out << h.stage
	}
	mut sorted := []int{}
	for s in out {
		if s !in sorted {
			sorted << s
		}
	}
	sorted.sort()
	return sorted
}

// Shorter is a config with fewer stages, and where each of its stages is
// in the longer: its stage k (1-based) is the longer's at[k − 1].
struct Shorter {
	config Config
	at     []int
}

// shorter halves each run of stages between two fixed ones, or none if no
// run is longer than a stage, or a spec names a stage (stageK.T), which
// moves.
fn shorter(config Config) ?Shorter {
	for s in config.specs {
		if s.contains('stage') {
			return none
		}
	}
	fixed := fixed_stages(config)
	mut at := []int{}
	mut renumber := map[int]int{}
	for q, s in fixed {
		at << s
		renumber[s] = at.len
		if q + 1 < fixed.len {
			run := fixed[q + 1] - s - 1
			for g in 0 .. run / 2 {
				// Evenly spread over the run.
				at << s + 1 + int(f64(g) * f64(run) / f64(run / 2))
			}
		}
	}
	if at.len == config.stages {
		return none
	}
	n := at.len
	p := config.pressure
	// The shorter column's stages keep their pressures at the ends, the
	// profile linear between them as the longer's is.
	mut drop := 0.0
	mut bottom := p.bottom
	if p.drop > 0.0 {
		first := if config.condenser == .none { 0 } else { 1 }
		bottom = p.top + p.drop * f64(config.stages - 1 - first)
		drop = 0.0
	}
	return Shorter{
		config: Config{
			...config
			stages:   n
			feeds:    config.feeds.map(Feed{
				...it
				stage: renumber[it.stage]
			})
			draws:    config.draws.map(Draw{
				...it
				stage: renumber[it.stage]
			})
			heaters:  config.heaters.map(Heater{
				...it
				stage: renumber[it.stage]
			})
			pressure: Pressure{
				...p
				drop:   drop
				bottom: bottom
			}
		}
		at:     at
	}
}

// stretched is a start for col from the shorter column's answer (x, u):
// each fixed stage a copy of its own, and each run between two fixed
// stages the shorter's interior stages of that run in order, the one whose
// liquid differs least from the next stage's (the pinch) repeated as often
// as the run needs, or the fixed stage above where the shorter kept none.
fn (col &Column) stretched(short &Column, sh Shorter, x []f64, u []f64) ([]f64, []f64) {
	fixed := fixed_stages(col.config)
	mut src := []int{len: col.n} // each stage's source in the shorter, 0-based
	for q, s in fixed {
		ks := sh.at.index(s)
		src[s - 1] = ks
		if q + 1 == fixed.len {
			break
		}
		e := fixed[q + 1]
		ke := sh.at.index(e)
		run := e - s - 1 // the run's stages in col
		kept := ke - ks - 1 // and in the shorter
		mut j := s // stage s + 1's place, 0-based
		if kept == 0 {
			for _ in 0 .. run {
				src[j] = ks
				j++
			}
			continue
		}
		mut pinch := ks + 1
		mut least := math.inf(1)
		for k in ks + 1 .. ke {
			d := short.liquid_change(x, k)
			if d < least {
				least = d
				pinch = k
			}
		}
		for k in ks + 1 .. ke {
			copies := if k == pinch { run - kept + 1 } else { 1 }
			for _ in 0 .. copies {
				src[j] = k
				j++
			}
		}
	}
	mut xs := []f64{len: col.nvar}
	for jj in 0 .. col.n {
		k := src[jj]
		for q in 0 .. col.c {
			xs[col.l_at(jj, q)] = x[short.l_at(k, q)]
			xs[col.v_at(jj, q)] = x[short.v_at(k, q)]
		}
		xs[col.t_at(jj)] = x[short.t_at(k)]
	}
	return xs, u.clone()
}

// liquid_change is Σ|xᵢ − x'ᵢ| between stage k's liquid and stage k + 1's.
fn (col &Column) liquid_change(x []f64, k int) f64 {
	mut lk := 0.0
	mut lk1 := 0.0
	for q in 0 .. col.c {
		lk += x[col.l_at(k, q)]
		lk1 += x[col.l_at(k + 1, q)]
	}
	mut d := 0.0
	for q in 0 .. col.c {
		d += math.abs(x[col.l_at(k, q)] / lk - x[col.l_at(k + 1, q)] / lk1)
	}
	return d
}

// from_fewer_stages solves the column from the shorter column's answer, by
// Naphtali–Sandholm, the shorter solved by solve itself.
fn (col &Column) from_fewer_stages(params SolveParams) !Solution {
	sh := shorter(col.config) or { return error('no shorter column: no run of stages to halve') }
	short := new_column(col.fluid, sh.config)!
	// A column with one end is taken from an easier spec at its own stages alone.
	both := col.config.condenser != .none && col.config.reboiler != .none
	ss := short.solve(SolveParams{
		...params
		second_start: params.second_start && both
	}) or {
		return error('the column of ${sh.config.stages} stages: ${err.msg()}')
	}
	x0, u0 := col.stretched(short, sh, ss.x, ss.u)
	sol := col.newton(x0, u0, params.newton)!
	return Solution{
		...sol
		method: 'Naphtali–Sandholm, from fewer stages (${sh.config.stages})'
	}
}

// Continuation in the trays' efficiencies (M16's step 11): a column with them is solved
// with perfect trays first, by everything above, and Newton then brings them in from that
// answer, the whole way at once where it can and in steps where it can't. Inside-out's
// component balances are a tridiagonal system because each vapour leaves in equilibrium
// with its own liquid, which these don't.
fn (col &Column) from_perfect_trays(params SolveParams) !Solution {
	perfect := new_column(col.fluid, Config{
		...col.config
		efficiency:   1.0
		efficiencies: []
	})!
	first := perfect.solve(params) or {
		// What only the real trays can meet, a T on a stage for one, is left to Newton.
		why := err
		x0, u0 := col.start_as(params.start)!
		sol := col.newton(x0, u0, params.newton) or {
			return error('${err.msg()}; and with perfect trays: ${why.msg()}')
		}
		return Solution{
			...sol
			fallback: 'with perfect trays: ${why.msg()}'
		}
	}
	mut at := first
	mut iterations := 0
	mut done, mut step := 0.0, 1.0
	mut tried := 0
	for done < 1.0 {
		next := math.min(1.0, done + step)
		moved := Column{
			...*col
			eff: col.eff.map(1.0 - next * (1.0 - it))
		}
		tried++
		at = (if next == 1.0 { *col } else { moved }).newton(at.x, at.u, NewtonParams{
			...params.newton
			max_iterations: math.min(params.newton.max_iterations, step_iterations)
		}) or {
			why := err.msg()
			step *= 0.5
			if step < smallest_step || tried >= most_steps {
				return error('it was solved with perfect trays, and ${quantity.figures(100 * done, 3)} % of the way from them to the efficiencies given: ${why}')
			}
			continue
		}
		iterations += at.iterations
		done = next
		step *= 2.0
	}
	return Solution{
		...at
		method:     'Naphtali–Sandholm, from perfect trays'
		iterations: iterations
		outer:      first.outer
		inner:      first.inner
		fallback:   first.fallback
	}
}

// Continuation in a spec (M16's step 10): a column with a condenser or a reboiler alone,
// which nothing else solves, is solved at the ratio its start is made for, and its own
// spec then brought in from what it's worth there, a step at a time, each solve from the
// last one's answer. A reboiled absorber's start knows nothing of what its liquid takes
// up on the way down, so that asked for a flow of bottoms Newton wanders, as Seader,
// Henley and Roper's Example 10.8 did, where a boil-up ratio, a duty or a purity finds
// its way from the same start.

// A step that takes more than step_iterations of Newton's is too long, and is halved, to
// smallest_step of the way at the least; most_steps are tried in all.
const step_iterations = 15
const smallest_step = 1.0 / 64.0
const most_steps = 24

fn (col &Column) from_an_easier_spec(params SolveParams) !Solution {
	if col.config.specs.len != 1 {
		return error('it has more than one spec')
	}
	reboiled := col.config.reboiler != .none
	easy := new_column(col.fluid, Config{
		...col.config
		specs: [if reboiled { 'boilup_ratio = 1' } else { 'reflux_ratio = 2' }]
	})!
	mut at := easy.solve_from(params.start, params) or {
		return error('${easy.config.specs[0]} in its place is no easier')
	}
	sides := col.spec_values(at.x, at.u)!
	apart := sides[0][0] - sides[0][1]
	mut done, mut step := 0.0, 1.0
	mut tried := 0
	for done < 1.0 {
		next := math.min(1.0, done + step)
		moved := Column{
			...*col
			specs: Specs{
				...col.specs
				shift: [apart * (1.0 - next)]
			}
		}
		tried++
		at = moved.newton(at.x, at.u, NewtonParams{
			...params.newton
			max_iterations: step_iterations
		}) or {
			step *= 0.5
			if step < smallest_step || tried >= most_steps {
				return error('from ${easy.config.specs[0]}, its spec was met ${quantity.figures(100 * done, 3)} % of the way')
			}
			continue
		}
		done = next
		step *= 2.0
	}
	return Solution{
		...at
		method:   '${at.method}, from ${easy.config.specs[0]}'
		fallback: 'nothing reached its spec from its own start'
	}
}
