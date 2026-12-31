module flash

import math
import numeric
import quantity
import thermo

// Phase is one phase of a flash result.
pub struct Phase {
pub:
	label thermo.PhaseLabel
	// state is the phase at its own composition, one mole in all.
	state thermo.State
	// fraction is the share of the feed's moles in this phase.
	fraction f64
}

// Path says how a flash reached its answer.
pub enum Path {
	single_phase // the feed was stable
	substitution // successive substitution converged
	newton       // Newton on the Gibbs energy finished the split
	own_line     // a pure model's own saturation line (thermo.Saturates, M5b's D13)
}

// FlashResult is a converged flash (D7).
pub struct FlashResult {
pub:
	t f64
	p f64
	z []f64 // the feed, normalised
	// beta is the vapour fraction: the fraction of the phase labelled
	// vapour, or 0 with none (M6's D9).
	beta f64
	// phases are in order of increasing mass density, one to max_phases of
	// them (M6's D8), labelled by D9: at most one vapour, and of two
	// liquids the denser liquid2.
	phases []Phase
	path   Path
	// iterations counts the split's successive-substitution and Newton
	// steps, not the stability test's.
	iterations int
	stability  Stability // the feed's stability test
}

// FlashParams are the PT flash's options.
@[params]
pub struct FlashParams {
pub:
	// A split is converged when every |ln fᵢⱽ − ln fᵢᴸ| ≤ tol.
	tol f64 = 1e-12
	// verify re-tests each phase of a split for stability, with the other
	// phases as trials (D3). An unstable phase starts one more, up to
	// max_phases (M6's D8); one beyond is a FlashError (.more_phases). It
	// roughly doubles the cost of a split. Without it, a split is two
	// phases, as converged.
	verify    bool = true
	max_steps int  = 200
}

// Successive substitution steps before Newton on G takes over.
const split_ss_before_newton = 20
// A split whose every |ln Kᵢ| is below this has collapsed onto the feed.
const split_trivial_tol = 1e-4
// A K-value is held within e^±700 so that it, and the mole fractions it
// makes, stay finite doubles. A component whose K would lie beyond that,
// such as tripalmitin's below 150 K, has a mole fraction below 1e-300 in
// one phase: zero to double precision.
const ln_k_max = 700.0
// Below this mole fraction in either phase a component's fugacities aren't
// compared: its amount there is zero to double precision, and it can't be
// represented well enough for the two to agree.
pub const trace_floor = 1e-300

// k_of turns ln K into K, held within e^±ln_k_max.
fn k_of(lnk f64) f64 {
	return math.exp(math.max(-ln_k_max, math.min(ln_k_max, lnk)))
}

// pt flashes a feed z at (T, P), for any thermo.PhaseModel (D4, and M6's
// D3): an equation of state's by thermo.by_roots, or a Fluid's own.
//
// It first tests the feed's stability. A stable feed is one phase, labelled
// by its phase identification parameter. An unstable one is split into two
// phases by successive substitution on the K-values,
//
//     ln Kᵢ ← ln φᵢᴸ(x) − ln φᵢⱽ(y),
//
// with x, y and β from Rachford–Rice at each step and Michelsen's
// dominant-eigenvalue extrapolation every fifth step, kept only if it lowers
// the residual max |ln fᵢⱽ − ln fᵢᴸ|. Rachford–Rice may
// return β outside [0, 1] along the way (the negative flash), which keeps
// the iteration going where a clipped β would stall. A split still going
// after 20 steps, as near a critical point, switches to Newton's method on
// the Gibbs energy in the vapour mole numbers, minimising G itself.
//
// The first K-values come from the stability test's unstable trial of lowest
// tm. The test stops at the first proof of instability once Wilson's two
// trials have run (first_proof). If no split from its trials stands, or a
// phase of one is unstable, it runs all its trials, and the split starts from
// each unstable one in turn, lowest tm first.
// Each phase is the model's of lower Gibbs energy (an equation of state's
// volume root).
//
// With params.verify, each phase of the split is tested for stability with
// the other as a trial, and an unstable one's trial starts a third phase
// (M6's D8, Michelsen's stage-wise flash): the three split by substitution
// on the multiphase Rachford–Rice and Newton on G (multi.v), and verified
// in turn. A phase that leaves on the way leaves a split of two, verified
// again. A fourth phase is .more_phases.
//
// The phases are named by D9 (labelled): by their model's phase_label, at
// most one vapour, and of two liquids the denser liquid2, in order of
// increasing mass density. A split is accepted only with every |ln fᵢⱼ −
// ln fᵢₖ| ≤ tol, every fraction in (0, 1), and, with params.verify, no
// phase unstable. Anything else is a FlashError.
pub fn pt(model thermo.PhaseModel, t f64, p f64, z []f64, params FlashParams) !FlashResult {
	if !(params.tol > 0.0) || params.max_steps < 1 {
		return fail(.bad_input, 'tol and max_steps must be positive')
	}
	m := thermo.for_one_thread(model)
	// One proof of instability is enough to start a split from, so the trials
	// stop at the first after Wilson's two. A split that doesn't stand from
	// those gets them all.
	stab := stability(m, t, p, z, first_proof: true)!
	feed := normalised(z)
	if stab.stable {
		st := m.phase(t, p, feed, .stable) or {
			return fail(.no_volume_root, 'the feed at ${quantity.said(t, .temperature)} and ${quantity.said(p, .pressure)}: ${err}')
		}
		label := m.phase_label(st)
		return FlashResult{
			t:         t
			p:         p
			z:         feed
			beta:      if label == .vapor { 1.0 } else { 0.0 }
			phases:    [Phase{label, st, 1.0}]
			path:      .single_phase
			stability: stab
		}
	}
	sp := Splitter{
		m:       m
		t:       t
		p:       p
		z:       feed
		present: []int{len: feed.len, init: index}.filter(feed[it] > 0.0)
		params:  params
	}
	return sp.from_trials(stab) or {
		if !stab.stopped {
			return err
		}
		sp.from_trials(stability(m, t, p, z)!)!
	}
}

// from_trials splits the feed from each of a stability test's unstable trials
// in turn, lowest tm first, and returns the first split that stands.
fn (sp Splitter) from_trials(stab Stability) !FlashResult {
	mut last := IError(fail(.no_convergence, 'no starting K-values'))
	mut more := ?IError(none)
	for k0 in sp.starts(stab) {
		split := sp.split(k0) or {
			last = err
			continue
		}
		// A split with an unstable phase may be a local minimum of G that
		// another start avoids, so it isn't the end. (A verified split is
		// the global one: no phase anywhere lies below either phase's
		// tangent plane.) But if no start does better, that split's proof of
		// a further phase is the answer, not a later start's failure.
		return sp.result(split, stab) or {
			if err is FlashError && err.kind == .more_phases {
				more = err
			}
			last = err
			continue
		}
	}
	return more or { last }
}

// check_feed refuses a feed that isn't one: the wrong length for the
// model, a negative or non-finite amount, or no moles at all.
fn check_feed(m thermo.PhaseModel, z []f64) ! {
	if z.len != m.components().len {
		return fail(.bad_input, 'z has ${z.len} entries, but the model has ${m.components().len} components')
	}
	for i, zi in z {
		if !(zi >= 0.0) || !math.is_finite(zi) {
			return fail(.bad_input, 'z[${i}] = ${zi} is not a mole fraction')
		}
	}
	if !(numeric.sum(z) > 0.0) {
		return fail(.bad_input, 'the feed has no moles')
	}
}

fn normalised(z []f64) []f64 {
	total := numeric.sum(z)
	return z.map(it / total)
}

// Splitter is one two-phase split at (T, P).
struct Splitter {
	m       thermo.PhaseModel
	t       f64
	p       f64
	z       []f64
	present []int
	params  FlashParams
}

// Split is a converged two-phase split, before labelling.
struct Split {
	beta       f64 // the fraction in phase y
	liquid     f64 // 1 − β, kept separately for a trace
	x          []f64
	y          []f64
	sx         thermo.State
	sy         thermo.State
	path       Path
	iterations int
}

// starts lists the K-values to start from: one from each unstable trial,
// lowest tm first. From an unstable trial phase W (tm = −ln ΣW) the
// stationarity condition Wᵢφᵢ(w) = zᵢφᵢ(z) gives Kᵢ = Wᵢ/zᵢ, taking W as
// phase y. It doesn't matter whether W is the lighter phase: K and 1/K
// describe the same split with the roles swapped (Rachford–Rice gives
// β′ = 1 − β, x′ = y, y′ = x), every step after mirrors the other, and
// result labels the phases by density at the end.
fn (sp Splitter) starts(stab Stability) [][]f64 {
	mut trials := stab.trials.filter(!it.trivial && it.tm < 0.0)
	trials.sort(a.tm < b.tm)
	mut out := [][]f64{}
	for tr in trials {
		scale := math.exp(-tr.tm) // ΣW
		out << []f64{len: sp.z.len, init: if sp.z[index] == 0.0 {
			1.0
		} else {
			scale * tr.w[index] / sp.z[index]
		}}
	}
	return out
}

// state is a phase of composition x at the root of lower Gibbs energy.
fn (sp Splitter) state(x []f64) !thermo.State {
	return sp.m.phase(sp.t, sp.p, x, .stable) or {
		return fail(.no_volume_root, 'a phase at ${quantity.said(sp.t, .temperature)} and ${quantity.said(sp.p, .pressure)}: ${err}')
	}
}

// residual is max |ln fᵢ(y) − ln fᵢ(x)|, over the components above
// trace_floor in both phases.
fn (sp Splitter) residual(x []f64, sx thermo.State, y []f64, sy thermo.State) f64 {
	mut worst := 0.0
	for i in sp.present {
		if x[i] < trace_floor || y[i] < trace_floor {
			continue
		}
		worst = math.max(worst, math.abs(math.log(y[i]) + sy.ln_phi[i] - math.log(x[i]) - sx.ln_phi[i]))
	}
	return worst
}

// split runs successive substitution with DEM from K-values k0, and Newton
// on G if substitution is slow.
fn (sp Splitter) split(k0 []f64) !Split {
	nc := sp.z.len
	mut lnk := k0.map(math.log(it))
	mut last_step := []f64{}
	mut since_dem := 0
	mut tried_newton := false
	// After an extrapolation, the plain step it replaced and the residual of
	// the split it was made from, until the next step has judged it.
	mut plain := []f64{}
	mut res_before := 0.0
	for iter in 1 .. sp.params.max_steps + 1 {
		rr := numeric.rachford_rice(sp.z, lnk.map(k_of(it))) or {
			return fail(.no_convergence, 'the K-values left the two-phase range: ${err.msg()}')
		}
		sx := sp.state(rr.x)!
		sy := sp.state(rr.y)!
		res := sp.residual(rr.x, sx, rr.y, sy)
		if plain.len > 0 {
			// An extrapolation is kept only if it lowers the residual, as
			// Michelsen and Mollerup keep one only if it lowers G. One that
			// overshoots can carry the split off towards the feed, where it
			// collapses or crawls (a natural gas at 265 K and 81 bar).
			// Otherwise the plain step is taken, and this one counts as a step.
			if !(res < res_before) {
				lnk = plain.clone()
				plain = []f64{}
				continue
			}
			plain = []f64{}
		}
		if res <= sp.params.tol {
			if !(rr.beta > 0.0 && rr.liquid > 0.0) {
				return fail(.no_convergence, 'the split converged to β = ${rr.beta}, outside (0, 1)')
			}
			return Split{
				beta:       rr.beta
				liquid:     rr.liquid
				x:          rr.x
				y:          rr.y
				sx:         sx
				sy:         sy
				path:       .substitution
				iterations: iter - 1
			}
		}
		mut collapsed := true
		for i in sp.present {
			if math.abs(lnk[i]) >= split_trivial_tol {
				collapsed = false
			}
		}
		if collapsed {
			return fail(.no_convergence, 'the split collapsed onto the feed (every |ln K| < ${split_trivial_tol})')
		}
		if iter > split_ss_before_newton && !tried_newton && rr.beta > 0.0 && rr.liquid > 0.0 {
			tried_newton = true
			v0 := sp.present.map(rr.beta * rr.y[it])
			if done := sp.newton(v0) {
				// minimize can also stop where G stops showing progress, so
				// the split is held to the same test as substitution's.
				if sp.residual(done.x, done.sx, done.y, done.sy) <= sp.params.tol {
					return Split{
						...done
						iterations: iter - 1 + done.iterations
					}
				}
			}
			// Newton failed from here: carry on substituting.
		}
		mut next := []f64{len: nc}
		for i in sp.present {
			next[i] = sx.ln_phi[i] - sy.ln_phi[i]
		}
		step := []f64{len: nc, init: next[index] - lnk[index]}
		since_dem++
		if since_dem >= 5 && last_step.len > 0 {
			since_dem = 0
			// Michelsen's dominant-eigenvalue extrapolation, as in stability.
			lambda := numeric.dot(step, step) / numeric.dot(last_step, step)
			if lambda > 0.0 && lambda < 1.0 {
				jump := lambda / (1.0 - lambda)
				acc := []f64{len: nc, init: next[index] + jump * step[index]}
				if _ := numeric.rachford_rice(sp.z, acc.map(k_of(it))) {
					plain = next.clone()
					res_before = res
					next = acc.clone()
				}
			}
		}
		last_step = step.clone()
		lnk = next.clone()
	}
	return fail(.no_convergence, 'the split did not converge in ${sp.params.max_steps} steps')
}

// Gibbs is a split's G/RT as a numeric.Objective, for newton. (A struct,
// not a closure: see numeric/functions.v.)
struct Gibbs {
	sp Splitter
}

fn (o Gibbs) eval(v []f64, mut g []f64, mut h []f64) !f64 {
	return o.sp.gibbs(v, mut g, mut h)
}

// newton minimises the Gibbs energy over the vapour mole numbers v (one mole
// of feed; the liquid has l = z − v), from v0 over the components present.
// With V = Σv, y = v/V, L = 1 − V and x = l/L (Michelsen & Mollerup,
// chapter 10):
//
//     G/RT = Σᵢ vᵢ(ln yᵢ + ln φᵢ(y)) + Σᵢ lᵢ(ln xᵢ + ln φᵢ(x)),
//     gᵢ = ln fᵢ(y) − ln fᵢ(x),
//     Hᵢⱼ = (δᵢⱼ/yᵢ − 1 + Φⱽᵢⱼ)/V + (δᵢⱼ/xᵢ − 1 + Φᴸᵢⱼ)/L,
//
// where Φ is each phase's n·∂ln φᵢ/∂nⱼ. At a two-phase minimum H is
// positive definite.
fn (sp Splitter) newton(v0 []f64) !Split {
	// G is a sum of terms vᵢ ln fᵢ that don't vanish at the minimum, and its
	// rounding is a few ε times their size.
	mut g := []f64{len: v0.len}
	mut h := []f64{len: v0.len * v0.len}
	sp.gibbs(v0, mut g, mut h)!
	scale := sp.gibbs_scale(v0)!
	sol := numeric.minimize(Gibbs{sp}, v0,
		gtol:     sp.params.tol
		fscale:   scale
		max_iter: 50
	)!
	nc := sp.z.len
	mut x := []f64{len: nc}
	mut y := []f64{len: nc}
	mut vt, mut lt := 0.0, 0.0
	for j, i in sp.present {
		vt += sol.x[j]
		lt += sp.z[i] - sol.x[j]
	}
	for j, i in sp.present {
		y[i] = sol.x[j] / vt
		x[i] = (sp.z[i] - sol.x[j]) / lt
	}
	sx := sp.state(x)!
	sy := sp.state(y)!
	return Split{
		beta:       vt
		liquid:     lt
		x:          x
		y:          y
		sx:         sx
		sy:         sy
		path:       .newton
		iterations: sol.iterations
	}
}

// gibbs is G/RT of the split with vapour mole numbers v, with its gradient
// and Hessian, for newton.
fn (sp Splitter) gibbs(v []f64, mut g []f64, mut h []f64) !f64 {
	nc := sp.z.len
	k := sp.present.len
	mut vt, mut lt := 0.0, 0.0
	for j, i in sp.present {
		if !(v[j] > 0.0) || !(v[j] < sp.z[i]) {
			return error('a mole number left (0, zᵢ)')
		}
		vt += v[j]
		lt += sp.z[i] - v[j]
	}
	mut x := []f64{len: nc}
	mut y := []f64{len: nc}
	for j, i in sp.present {
		y[i] = v[j] / vt
		x[i] = (sp.z[i] - v[j]) / lt
	}
	sy := sp.state(y)!
	sx := sp.state(x)!
	dy := sp.m.ln_phi_derivs(sy)!.dn
	dx := sp.m.ln_phi_derivs(sx)!.dn
	mut gibbs := 0.0
	for j, i in sp.present {
		fy := math.log(y[i]) + sy.ln_phi[i]
		fx := math.log(x[i]) + sx.ln_phi[i]
		gibbs += v[j] * fy + (sp.z[i] - v[j]) * fx
		g[j] = fy - fx
		for l, q in sp.present {
			mut hv := dy[i * nc + q] - 1.0
			mut hl := dx[i * nc + q] - 1.0
			if i == q {
				hv += 1.0 / y[i]
				hl += 1.0 / x[i]
			}
			h[j * k + l] = hv / vt + hl / lt
		}
	}
	return gibbs
}

// gibbs_scale is the size of the terms G is summed from, Σ|vᵢ ln fᵢⱽ| +
// |lᵢ ln fᵢᴸ|, for minimize's fscale.
fn (sp Splitter) gibbs_scale(v []f64) !f64 {
	nc := sp.z.len
	mut vt, mut lt := 0.0, 0.0
	for j, i in sp.present {
		vt += v[j]
		lt += sp.z[i] - v[j]
	}
	mut x := []f64{len: nc}
	mut y := []f64{len: nc}
	for j, i in sp.present {
		y[i] = v[j] / vt
		x[i] = (sp.z[i] - v[j]) / lt
	}
	sy := sp.state(y)!
	sx := sp.state(x)!
	mut s := 0.0
	for j, i in sp.present {
		s += math.abs(v[j] * (math.log(y[i]) + sy.ln_phi[i])) +
			math.abs((sp.z[i] - v[j]) * (math.log(x[i]) + sx.ln_phi[i]))
	}
	return s
}

// mass_density is a phase's mass per volume, kg/m³. It's what D6's "less
// dense" means. Molar volume isn't a substitute: in a mixture of very
// different sizes, the methane-rich phase of methane and n-decane at 300 K
// and 200 bar has the smaller molar volume, yet weighs 168 kg/m³ against
// the decane-rich phase's 585.
fn mass_density(m thermo.PhaseModel, st thermo.State) f64 {
	comps := m.components()
	mut mass := 0.0
	for i, n in st.n {
		mass += n * comps[i].mw
	}
	return mass / st.v
}

// verify_tol is the tm a converged phase may show against its own split
// before it counts as unstable: 1e-8, or ten times a looser flash
// tolerance, since an answer good only to tol has tm of about that size.
fn verify_tol(tol f64) f64 {
	return math.max(1e-8, 10.0 * tol)
}

// result verifies a split's two phases with params.verify, each with the
// other as a trial, and grows it by an unstable one's trial to three (D8);
// then names them by D9.
fn (sp Splitter) result(s Split, stab Stability) !FlashResult {
	if sp.params.verify {
		for pair in [[s.x, s.y], [s.y, s.x]] {
			check := stability(sp.m, sp.t, sp.p, pair[0],
				trials: [pair[1]]
				tol:    verify_tol(sp.params.tol)
			)!
			if !check.stable {
				inc := check.incipient() or {
					return fail(.more_phases, 'a phase of the split at ${quantity.said(sp.t, .temperature)} and ${quantity.said(sp.p, .pressure)} is unstable')
				}
				mu := Multi{
					m:       sp.m
					t:       sp.t
					p:       sp.p
					z:       sp.z
					present: sp.present
					params:  sp.params
				}
				return mu.grown([s.y, s.x], [s.beta, s.liquid], inc.w, stab)
			}
		}
	}
	return labelled(sp.m, sp.t, sp.p, sp.z, [s.sy, s.sx], [s.beta, s.liquid], s.path, s.iterations,
		stab)
}
