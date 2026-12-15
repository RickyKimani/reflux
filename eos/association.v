module eos

import math
import numeric

// Association is Wertheim's first-order perturbation theory (D4), shared by
// CPA and PC-SAFT, in Michelsen and Hendriks' form (Fluid Phase Equilib.
// 180, 165–174, 2001).
//
// Each component i carries sites of three kinds: nᴬ donors (A), nᴮ
// acceptors (B), which bond only with each other, and nᶜ sites (C) that
// bond with each other, as in a 1A acid. A group g is one kind on one
// component, with mᵍ sites and a fraction Xᵍ of them not bonded. With the
// association strength Δᵢⱼ between components i and j (m³/mol), the model's
// own, Q is
//
//     Q(X) = Σ_g nᵍmᵍ(ln Xᵍ − Xᵍ + 1) − 1/(2V)·Σ_g Σ_h c_gh·nᵍnʰmᵍmʰ·XᵍXʰ·Δᵍʰ,
//
// with nᵍ the mole number of g's component and c_gh 1 where g's and h's
// sites bond. Its stationary point is the mass action law,
//
//     Xᵍ = 1/(1 + Σ_h c_gh·(nʰ/V)·mʰXʰΔᵍʰ),
//
// and its value there is Aᵃˢˢᵒᶜ/RT = Σ_g nᵍmᵍ(ln Xᵍ − Xᵍ/2 + 1/2). Because
// ∂Q/∂X = 0 there, F's first derivatives in any θ of (T, V, n) are Q's at
// fixed X, and its second are
//
//     F_θφ = Q_θφ + Q_θX·X_φ,   X_φ = −Q_XX⁻¹·Q_Xφ,
//
// one factorisation of Q_XX for all of them. energy computes exactly that:
// X's first derivatives by that solve, then Q on hyper-duals, whose ε₁ε₂
// part is then F_θφ (Q_X·X_θφ vanishing with Q_X).
//
// Δᵢⱼ = gᵢⱼ(T, V, n)·Kᵢⱼ(T): the model gives its contact value g (CPA's
// 1/(1 − 1.9η), PC-SAFT's hard-sphere gᵢⱼ) and its size sᵢⱼ (CPA's bᵢⱼ,
// PC-SAFT's σᵢⱼ³); strengths gives Kᵢⱼ = sᵢⱼ·βᵢⱼ·(exp(εᵢⱼ/T) − 1) by the
// combining rule, ε as ε/R in K.
pub struct Association {
pub:
	rule   Rule
	groups []Group
mut:
	comps  []AssocComponent
	bonds  []bool // G×G: whether group g's sites bond with group h's
	pair   []int  // nc×nc: the CrossPair given for i and j, or −1
	active []bool // nc×nc: whether i and j associate at all
	pairs  []CrossPair
}

// Sites are a component's association sites: na donors, nb acceptors and
// nc sites that bond with each other.
pub struct Sites {
pub:
	na int
	nb int
	nc int
}

// Scheme is Huang and Radosz's name for a site layout.
pub enum Scheme {
	s1a // one site bonding with itself: a carboxylic acid
	s2b // a donor and an acceptor: an alcohol
	s3b // a donor and two acceptors: water or a glycol in some papers
	s4c // two donors and two acceptors: water
}

// scheme is a scheme's sites.
pub fn scheme(s Scheme) Sites {
	return match s {
		.s1a { Sites{0, 0, 1} }
		.s2b { Sites{1, 1, 0} }
		.s3b { Sites{1, 2, 0} }
		.s4c { Sites{2, 2, 0} }
	}
}

// Rule is the combining rule for two self-associating components.
pub enum Rule {
	cr1 // εᵢⱼ = (εᵢ + εⱼ)/2, βᵢⱼ = √(βᵢβⱼ), Kᵢⱼ on sᵢⱼ
	ecr // Elliott's: Kᵢⱼ = √(KᵢᵢKⱼⱼ)
}

// AssocComponent is a component's association: its sites, ε/R (K) and β
// (dimensionless; the model's size gives Δ its volume). A component with no
// sites doesn't associate; one with acceptors alone, or donors alone,
// associates only through a CrossPair (D4's solvation, D7's acceptor-only
// sites).
pub struct AssocComponent {
pub:
	sites Sites
	eps   f64 // ε/R, K
	beta  f64
}

// CrossPair is a pair's own εᵢⱼ/R (K) and βᵢⱼ, each an expression in T
// (D9): solvation, or a fitted cross association in place of the rule.
pub struct CrossPair {
pub:
	i    int
	j    int
	eps  Param
	beta Param
}

// Group is one kind of site on one component.
pub struct Group {
pub:
	comp int
	kind u8 // 0 donor, 1 acceptor, 2 bonds with its own kind
	m    f64
}

// self_associating is whether a component's sites bond among themselves.
fn (s Sites) self_associating() bool {
	return (s.na > 0 && s.nb > 0) || s.nc > 0
}

fn (s Sites) bonds_with(o Sites) bool {
	return (s.na > 0 && o.nb > 0) || (s.nb > 0 && o.na > 0) || (s.nc > 0 && o.nc > 0)
}

// association is the term over comps (every component of the model, in its
// order, one with no sites for an inert one).
pub fn association(comps []AssocComponent, rule Rule, pairs []CrossPair) !Association {
	nc := comps.len
	mut groups := []Group{}
	for i, c in comps {
		s := c.sites
		if s.na < 0 || s.nb < 0 || s.nc < 0 {
			return refuse('association', 'component ${i} has a negative count of sites: ${s}')
		}
		if !(c.eps >= 0.0) || !(c.beta >= 0.0) || !math.is_finite(c.eps) || !math.is_finite(c.beta) {
			return refuse('association', 'component ${i} needs a finite, non-negative ε/R and β, not ${c.eps} K and ${c.beta}')
		}
		if s.self_associating() && !(c.eps > 0.0 && c.beta > 0.0) {
			return refuse('association', 'component ${i} has sites that bond with each other (${s}) but ε/R = ${c.eps} K and β = ${c.beta}: both must be positive')
		}
		if s.na > 0 {
			groups << Group{i, 0, f64(s.na)}
		}
		if s.nb > 0 {
			groups << Group{i, 1, f64(s.nb)}
		}
		if s.nc > 0 {
			groups << Group{i, 2, f64(s.nc)}
		}
	}
	mut pair := []int{len: nc * nc, init: -1}
	for k, p in pairs {
		if p.i < 0 || p.j < 0 || p.i >= nc || p.j >= nc || p.i == p.j {
			return refuse('association', 'a cross pair names components ${p.i} and ${p.j}, of ${nc}: it needs two different ones')
		}
		if pair[p.i * nc + p.j] >= 0 {
			return refuse('association', 'components ${p.i} and ${p.j} have two cross pairs')
		}
		if !comps[p.i].sites.bonds_with(comps[p.j].sites) {
			return refuse('association', "a cross pair joins components ${p.i} and ${p.j}, whose sites (${comps[p.i].sites}, ${comps[p.j].sites}) can't bond: a donor needs an acceptor")
		}
		pair[p.i * nc + p.j] = k
		pair[p.j * nc + p.i] = k
	}
	mut active := []bool{len: nc * nc}
	for i in 0 .. nc {
		for j in 0 .. nc {
			active[i * nc + j] = pair[i * nc + j] >= 0
				|| (comps[i].sites.self_associating() && comps[j].sites.self_associating()
					&& comps[i].sites.bonds_with(comps[j].sites))
		}
	}
	ng := groups.len
	mut bonds := []bool{len: ng * ng}
	for g, a in groups {
		for h, b in groups {
			kinds := (a.kind == 0 && b.kind == 1) || (a.kind == 1 && b.kind == 0)
				|| (a.kind == 2 && b.kind == 2)
			bonds[g * ng + h] = kinds && active[a.comp * nc + b.comp]
		}
	}
	return Association{
		rule:   rule
		groups: groups
		comps:  comps
		bonds:  bonds
		pair:   pair
		active: active
		pairs:  pairs
	}
}

// associates is whether any component does: a model with no sites needs no
// association term at all.
pub fn (a &Association) associates() bool {
	return a.bonds.any(it)
}

// strengths is Kᵢⱼ(T), nc×nc, the association strength without the
// model's contact value, on hyper-duals in T: size is sᵢⱼ, nc×nc, the
// model's own (CPA's bᵢⱼ, PC-SAFT's σᵢⱼ³), in m³/mol.
pub fn (a &Association) strengths(t Hd, size []f64) []Hd {
	nc := a.comps.len
	mut k := []Hd{len: nc * nc}
	for i in 0 .. nc {
		for j in i .. nc {
			if !a.active[i * nc + j] {
				continue
			}
			mut kij := hd(0.0)
			p := a.pair[i * nc + j]
			if p >= 0 {
				eps := jet_hd(a.pairs[p].eps.at(t.re), t)
				beta := jet_hd(a.pairs[p].beta.at(t.re), t)
				kij = beta * ((eps / t).exp().add(-1.0)).scale(size[i * nc + j])
			} else if a.rule == .ecr {
				ki := (t.inv().scale(a.comps[i].eps).exp().add(-1.0)).scale(size[i * nc + i] * a.comps[i].beta)
				kj := (t.inv().scale(a.comps[j].eps).exp().add(-1.0)).scale(size[j * nc + j] * a.comps[j].beta)
				kij = (ki * kj).sqrt()
			} else {
				eps := 0.5 * (a.comps[i].eps + a.comps[j].eps)
				beta := math.sqrt(a.comps[i].beta * a.comps[j].beta)
				kij = (t.inv().scale(eps).exp().add(-1.0)).scale(size[i * nc + j] * beta)
			}
			k[i * nc + j] = kij
			k[j * nc + i] = kij
		}
	}
	return k
}

const assoc_max_iter = 100

// solve is X, one fraction per group, at (V, n) for the strengths delta
// (Δᵢⱼ, nc×nc, m³/mol): successive substitution from X = 1 for a few
// steps, then Newton on Q, which Michelsen and Hendriks show converges from
// there, each step kept inside 0 < X ≤ 1 (a fraction that would leave it
// goes a fifth of the way to 0 instead). Newton runs on X scaled by itself,
// Xᵍ(1 + yᵍ): Q's Hessian then has −nᵍmᵍ on its diagonal and off it
// −nᵍmᵍnʰmʰΔᵍʰXᵍXʰ/V, which the mass action law keeps of the same order,
// where unscaled a strongly bonded group's 1/X² is 1e16 times the rest
// (3B at ρΔ = 1e8). It stops two steps after one of 1e-10, or once steps
// below 1e-6 stop contracting: rounding, which in a strongly associated
// 2B or 4C fluid is ε·√(ρΔ) of X (Q's curvature along X_A − X_B is that
// much smaller). Either way the answer must meet the mass action law to
// 1e-9, or it's refused. A group whose component is absent (nᵢ = 0) takes
// the mass action law at the others' X: what its ln φ needs.
pub fn (a &Association) solve(v f64, n []f64, delta []f64) ![]f64 {
	ng := a.groups.len
	nc := a.comps.len
	if n.len != nc || delta.len != nc * nc {
		return refuse('association', 'it has ${nc} components, given ${n.len} mole numbers and ${delta.len} strengths')
	}
	if !(v > 0.0) || !math.is_finite(v) {
		return refuse('association', 'V must be positive and finite, not ${v}')
	}
	for d in delta {
		if !(d >= 0.0) || !math.is_finite(d) {
			return refuse('association', 'a strength Δ is ${d} m³/mol: it must be finite and non-negative')
		}
	}
	mut x := []f64{len: ng, init: 1.0}
	mut w := []f64{len: ng} // nᵍmᵍ
	mut act := []int{}
	for g, gr in a.groups {
		w[g] = n[gr.comp] * gr.m
		if w[g] > 0.0 {
			act << g
		}
	}
	for _ in 0 .. 5 {
		mut next := []f64{len: ng}
		for g in 0 .. ng {
			next[g] = 1.0 / (1.0 + a.sum(g, x, w, v, delta))
		}
		x = next.clone()
	}
	na := act.len
	mut done := na == 0
	mut last := false
	mut prev := math.inf(1)
	for _ in 0 .. assoc_max_iter {
		if done {
			break
		}
		// Q's gradient and Hessian over the groups present.
		// Q's gradient and Hessian in y, Xᵍ = Xᵍ₀(1 + yᵍ), at y = 0.
		mut grad := []f64{len: na}
		mut hess := []f64{len: na * na}
		for r, g in act {
			grad[r] = w[g] * (1.0 - x[g] - x[g] * a.sum(g, x, w, v, delta))
			for c, h in act {
				hess[r * na + c] = if a.bonds[g * ng + h] {
					-w[g] * w[h] * delta[a.groups[g].comp * nc + a.groups[h].comp] * x[g] * x[h] / v
				} else {
					0.0
				}
			}
			hess[r * na + r] -= w[g]
		}
		lu := numeric.lu_factor(hess, na) or {
			return refuse('association', "Q's Hessian in X is singular at V = ${v}, n = ${n}: ${err.msg()}")
		}
		step := lu.solve(grad.map(-it))!
		mut big := 0.0
		for r, g in act {
			mut xn := x[g] * (1.0 + step[r])
			if !(xn > 0.0) {
				xn = 0.2 * x[g]
			}
			if xn > 1.0 {
				xn = 1.0
			}
			big = math.max(big, math.abs(xn - x[g]) / x[g])
			x[g] = xn
		}
		if !math.is_finite(big) {
			return refuse('association', 'X became ${x} at V = ${v}, n = ${n}')
		}
		// Newton is quadratic: a step of 1e-10 leaves the next at rounding,
		// so that next is the last.
		done = last || (big <= 1e-6 && big >= 0.5 * prev)
		last = big <= 1e-10
		prev = big
	}
	if !done {
		return refuse('association', 'X did not converge in ${assoc_max_iter} Newton steps at V = ${v}, n = ${n}')
	}
	for g in act {
		r := x[g] * (1.0 + a.sum(g, x, w, v, delta)) - 1.0
		if !(math.abs(r) <= 1e-9) {
			return refuse('association', 'X = ${x} misses the mass action law by ${r} at V = ${v}, n = ${n}')
		}
	}
	for g in 0 .. ng {
		if w[g] == 0.0 {
			x[g] = 1.0 / (1.0 + a.sum(g, x, w, v, delta))
		}
	}
	return x
}

// sum is Σ_h c_gh·(nʰmʰ/V)·Xʰ·Δᵍʰ.
fn (a &Association) sum(g int, x []f64, w []f64, v f64, delta []f64) f64 {
	ng := a.groups.len
	nc := a.comps.len
	ci := a.groups[g].comp
	mut s := 0.0
	for h in 0 .. ng {
		if a.bonds[g * ng + h] {
			s += w[h] * x[h] * delta[ci * nc + a.groups[h].comp]
		}
	}
	return s / v
}

// energy is Aᵃˢˢᵒᶜ/RT on hyper-duals at x, solve's answer at the real
// parts of v, n and delta: X's first derivatives along ε₁ and ε₂ by one
// factorisation of Q_XX, then Q, exact to second order (see Association).
pub fn (a &Association) energy(v Hd, n []Hd, delta []Hd, x []f64) !Hd {
	ng := a.groups.len
	nc := a.comps.len
	mut act := []int{}
	for g, gr in a.groups {
		if n[gr.comp].re * gr.m > 0.0 {
			act << g
		}
	}
	na := act.len
	mut xh := []Hd{len: ng, init: hd(x[index])}
	if na > 0 {
		vi := v.inv()
		mut hess := []f64{len: na * na}
		mut d1 := []f64{len: na}
		mut d2 := []f64{len: na}
		for r, g in act {
			gr := a.groups[g]
			wg := n[gr.comp].scale(gr.m)
			// Every group counts in Q_Xθ, an absent one too: its weight is 0
			// but its derivative along its own nₖ isn't.
			mut s := hd(0.0)
			for h, hr in a.groups {
				if a.bonds[g * ng + h] {
					s = s + n[hr.comp].scale(hr.m * x[h]) * delta[gr.comp * nc + hr.comp]
				}
			}
			// Q_XX scaled by X on both sides, as in solve.
			for c, h in act {
				hr := a.groups[h]
				if a.bonds[g * ng + h] {
					hess[r * na + c] = -wg.re * n[hr.comp].re * hr.m * delta[gr.comp * nc + hr.comp].re * x[g] * x[h] / v.re
				}
			}
			hess[r * na + r] -= wg.re
			// Q_Xᵍ at fixed X, whose ε parts are Q_Xθ along each direction.
			qx := wg.scale(1.0 / x[g] - 1.0) - wg * s * vi
			d1[r] = -qx.e1 * x[g]
			d2[r] = -qx.e2 * x[g]
		}
		lu := numeric.lu_factor(hess, na) or {
			return refuse('association', "Q's Hessian in X is singular: ${err.msg()}")
		}
		x1 := lu.solve(d1)!
		x2 := lu.solve(d2)!
		for r, g in act {
			xh[g] = Hd{x[g], x[g] * x1[r], x[g] * x2[r], 0.0}
		}
	}
	mut q := hd(0.0)
	mut pair := hd(0.0)
	for g, gr in a.groups {
		wg := n[gr.comp].scale(gr.m)
		q = q + wg * (xh[g].log() - xh[g]).add(1.0)
		for h, hr in a.groups {
			if a.bonds[g * ng + h] {
				pair = pair + wg * n[hr.comp].scale(hr.m) * xh[g] * xh[h] * delta[gr.comp * nc + hr.comp]
			}
		}
	}
	return q - pair.scale(0.5) / v
}
