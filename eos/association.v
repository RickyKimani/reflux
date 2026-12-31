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
// one factorisation of Q_XX for all of them (Bonded): F's gradient at fixed X,
// differentiated along φ with X moving by X_φ, is F_θφ.
//
// Δᵢⱼ = gᵢⱼ(T, V, n)·Kᵢⱼ(T): the model gives its contact value g (CPA's
// 1/(1 − 1.9η), PC-SAFT's hard-sphere gᵢⱼ) and its size sᵢⱼ (CPA's bᵢⱼ,
// PC-SAFT's σᵢⱼ³); strengths_at gives Kᵢⱼ = sᵢⱼ·βᵢⱼ·(exp(εᵢⱼ/T) − 1) by the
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
	links  []Link
}

// Link is two groups whose sites bond, g ≤ h, on components i and j. Q's sum over g and h
// has each twice, but a group's with itself once: half is 1/2 there and 1 elsewhere.
struct Link {
	g    int
	h    int
	i    int
	j    int
	half f64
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
	mut links := []Link{}
	for g in 0 .. ng {
		for h in g .. ng {
			if bonds[g * ng + h] {
				links << Link{g, h, groups[g].comp, groups[h].comp, if g == h { 0.5 } else { 1.0 }}
			}
		}
	}
	return Association{
		links:  links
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
	return a.links.len > 0
}

// strengths is Kᵢⱼ(T) and its T-derivative, nc×nc, the association strength without the
// model's contact value: size is sᵢⱼ, nc×nc, the model's own (CPA's bᵢⱼ, PC-SAFT's σᵢⱼ³),
// in m³/mol. Where two components don't associate, k and k_t are left as they are.
fn strengths_at[N](a &Association, t N, size []f64, mut k []N, mut k_t []N) {
	nc := a.comps.len
	ti := lift[N](1.0) / t
	for i in 0 .. nc {
		for j in i .. nc {
			ij := i * nc + j
			if !a.active[ij] {
				continue
			}
			p := a.pair[ij]
			mut kij := lift[N](0.0)
			mut kij_t := lift[N](0.0)
			if p >= 0 {
				eps, eps_t := param_at[N](&a.pairs[p].eps, t)
				beta, beta_t := param_at[N](&a.pairs[p].beta, t)
				e := nexp[N](eps * ti)
				kij = times[N](beta * plus[N](e, -1.0), size[ij])
				kij_t = times[N](beta_t * plus[N](e, -1.0) + beta * e * ti * (eps_t - eps * ti), size[ij])
			} else if a.rule == .ecr {
				ki, ki_t := own_strength[N](a.comps[i], ti, size[i * nc + i])
				kj, kj_t := own_strength[N](a.comps[j], ti, size[j * nc + j])
				kij = nsqrt[N](ki * kj)
				kij_t = times[N]((ki_t * kj + ki * kj_t) / kij, 0.5)
			} else {
				kij, kij_t = own_strength[N](AssocComponent{
					eps:  0.5 * (a.comps[i].eps + a.comps[j].eps)
					beta: math.sqrt(a.comps[i].beta * a.comps[j].beta)
				}, ti, size[ij])
			}
			k[ij] = kij
			k_t[ij] = kij_t
			k[j * nc + i] = kij
			k_t[j * nc + i] = kij_t
		}
	}
}

// own_strength is s·β·(exp(ε/T) − 1) and its T-derivative, −s·β·ε/T²·exp(ε/T).
fn own_strength[N](c AssocComponent, ti N, size f64) (N, N) {
	e := nexp[N](times[N](ti, c.eps))
	return times[N](plus[N](e, -1.0), size * c.beta), times[N](e * ti * ti, -size * c.beta * c.eps)
}

// Bonded is the association at one T and n, for many volumes. δᵍʰ = c_gh·Δᵍʰ/V are set by
// the model at each volume, with their first two derivatives in u = 1/V, and the fractions X
// are kept from one volume to the next, which is where the next search begins (M16's D3):
// a volume solver's steps are small, and two or three of Newton's then do. Nothing is
// allocated after it's made. It's one thread's own, as a volume function is.
@[heap]
struct Bonded {
	ng int
mut:
	w     []f64 // nᵍmᵍ, G
	x     []f64 // Xᵍ, G
	d0    []f64 // δ, G×G
	d1    []f64 // ∂δ/∂u
	d2    []f64 // ∂²δ/∂u²
	m     []f64 // the mass action law's matrix in ln X, factored, G×G
	y     []f64 // its right-hand side, then its answer
	s     []f64 // Σ_h nʰmʰXʰδᵍʰ
	warm  bool  // x is an answer, of the last volume
	steps int   // Newton's, in all
}

// bonded is the association at n moles, its fractions not yet looked for.
fn (a &Association) bonded(n []f64) &Bonded {
	ng := a.groups.len
	return &Bonded{
		ng: ng
		w:  []f64{len: ng, init: n[a.groups[index].comp] * a.groups[index].m}
		x:  []f64{len: ng, init: 1.0}
		d0: []f64{len: ng * ng}
		d1: []f64{len: ng * ng}
		d2: []f64{len: ng * ng}
		m:  []f64{len: ng * ng}
		y:  []f64{len: ng}
		s:  []f64{len: ng}
	}
}

// put sets δ for groups g and h, a number with its derivatives in u.
@[inline]
fn (mut b Bonded) put(g int, h int, d numeric.Jet) {
	gh, hg := g * b.ng + h, h * b.ng + g
	b.d0[gh] = d.v
	b.d0[hg] = d.v
	b.d1[gh] = d.d
	b.d1[hg] = d.d
	b.d2[gh] = d.dd
	b.d2[hg] = d.dd
}

const assoc_max_iter = 100

// solve finds X from the last volume's, or from X = 1 for the first volume and after one
// with no answer. It's false where it doesn't come to the mass action law.
fn (mut b Bonded) solve() bool {
	if !b.warm {
		// From X = 1, a few steps of substitution.
		for g in 0 .. b.ng {
			b.x[g] = 1.0
		}
		for _ in 0 .. 5 {
			for g in 0 .. b.ng {
				mut s := 0.0
				for h in 0 .. b.ng {
					s += b.w[h] * b.x[h] * b.d0[g * b.ng + h]
				}
				b.y[g] = 1.0 / (1.0 + s)
			}
			for g in 0 .. b.ng {
				b.x[g] = b.y[g]
			}
		}
	}
	b.warm = b.newton()
	return b.warm
}

// newton takes X from where it is to the mass action law, 1/Xᵍ = 1 + Sᵍ with Sᵍ =
// Σ_h nʰmʰXʰδᵍʰ, in ln X, each step yᵍ from
//
//     (1 + Sᵍ)·yᵍ + Σ_h nʰmʰXʰδᵍʰ·yʰ = 1/Xᵍ − 1 − Sᵍ.
//
// It's Newton's on Q with 1 + Sᵍ for the 1/Xᵍ on its diagonal, as Michelsen does (Ind.
// Eng. Chem. Res. 45, 8449–8453, 2006): the two are one number at the answer, so it still
// converges quadratically, and away from it each row's diagonal is larger than the rest of
// the row put together, by 1. So it's factored without pivoting, whatever X is, and a group
// whose component is absent (nᵢ = 0) needs no case of its own: it takes the mass action law
// at the others' X, which is what its ln φ needs. A fraction that a step would take to 0 or
// past it goes a fifth of the way instead, and one it would take past 1 stops there.
//
// A step of 1e-10 leaves the next at rounding, so that next is the last; or steps below 1e-6
// stop contracting, which is rounding too: in a strongly associated 2B or 4C fluid it's
// ε·√(ρΔ) of X. Either way the answer must meet the law to 1e-9. The matrix is left factored
// at the answer, for X's derivatives.
@[direct_array_access]
fn (mut b Bonded) newton() bool {
	ng := b.ng
	mut done, mut last := false, false
	mut prev := math.inf(1)
	for _ in 0 .. assoc_max_iter {
		for g in 0 .. ng {
			mut s := 0.0
			for h in 0 .. ng {
				a := b.w[h] * b.x[h] * b.d0[g * ng + h]
				b.m[g * ng + h] = a
				s += a
			}
			b.m[g * ng + g] += 1.0 + s
			b.s[g] = s
			b.y[g] = 1.0 / b.x[g] - 1.0 - s
		}
		if done {
			for g in 0 .. ng {
				if !(math.abs(b.x[g] * (1.0 + b.s[g]) - 1.0) <= 1e-9) {
					return false
				}
			}
			b.factor()
			return true
		}
		b.factor()
		b.back(mut b.y)
		b.steps++
		mut big := 0.0
		for g in 0 .. ng {
			mut xn := b.x[g] * (1.0 + b.y[g])
			if !(xn > 0.0) {
				xn = 0.2 * b.x[g]
			}
			if xn > 1.0 {
				xn = 1.0
			}
			big = math.max(big, math.abs(xn - b.x[g]) / b.x[g])
			b.x[g] = xn
		}
		if !math.is_finite(big) {
			return false
		}
		done = last || (big <= 1e-6 && big >= 0.5 * prev)
		last = big <= 1e-10
		prev = big
	}
	return false
}

// factor is m = LU in place, with no pivoting: every row's diagonal outweighs the rest.
@[direct_array_access]
fn (mut b Bonded) factor() {
	n := b.ng
	for k in 0 .. n {
		for r in k + 1 .. n {
			q := b.m[r * n + k] / b.m[k * n + k]
			b.m[r * n + k] = q
			for c in k + 1 .. n {
				b.m[r * n + c] -= q * b.m[k * n + c]
			}
		}
	}
}

// back solves LU·y = y.
@[direct_array_access]
fn (b &Bonded) back(mut y []f64) {
	n := b.ng
	for r in 1 .. n {
		for c in 0 .. r {
			y[r] -= b.m[r * n + c] * y[c]
		}
	}
	for r := n - 1; r >= 0; r-- {
		for c in r + 1 .. n {
			y[r] -= b.m[r * n + c] * y[c]
		}
		y[r] /= b.m[r * n + r]
	}
}

// along_u is Fᵃˢˢᵒᶜ with its first two derivatives in u at fixed T and n, X found first.
// With pᵍ = Σ_h nʰmʰXʰ·∂δᵍʰ/∂u, and y the change of ln X along u, M·y = −p:
//
//     ∂F/∂u = −½·Σ_g nᵍmᵍXᵍ·pᵍ,   ∂²F/∂u² = −½·ΣΣ nᵍmᵍXᵍ·nʰmʰXʰ·∂²δᵍʰ/∂u² − Σ_g nᵍmᵍXᵍ·pᵍ·yᵍ.
@[direct_array_access]
fn (mut b Bonded) along_u() ?numeric.Jet {
	if !b.solve() {
		return none
	}
	ng := b.ng
	mut f, mut f1, mut f2 := 0.0, 0.0, 0.0
	for g in 0 .. ng {
		mut p, mut q := 0.0, 0.0
		for h in 0 .. ng {
			wx := b.w[h] * b.x[h]
			p += wx * b.d1[g * ng + h]
			q += wx * b.d2[g * ng + h]
		}
		wx := b.w[g] * b.x[g]
		f += b.w[g] * (math.log(b.x[g]) - b.x[g] + 1.0) - 0.5 * wx * b.s[g]
		f1 -= 0.5 * wx * p
		f2 -= 0.5 * wx * q
		b.s[g] = wx * p
		b.y[g] = -p
	}
	b.back(mut b.y)
	for g in 0 .. ng {
		f2 -= b.s[g] * b.y[g]
	}
	return numeric.Jet{f, f1, f2}
}

// moved is X with its derivative along one direction of (T, V, n), given each group's
// amount nᵍmᵍ and each link's δ with theirs: M·y = −Σ_h Xʰ·∂(nʰmʰδᵍʰ), X′ = X·y. It asks
// for along_u at the state first, whose X and factored M it takes.
fn (b &Bonded) moved(links []Link, w []numeric.Jet, d []numeric.Jet) []numeric.Jet {
	mut y := []f64{len: b.ng}
	for k, l in links {
		y[l.g] -= b.x[l.h] * (w[l.h].d * d[k].v + w[l.h].v * d[k].d)
		if l.g != l.h {
			y[l.h] -= b.x[l.g] * (w[l.g].d * d[k].v + w[l.g].v * d[k].d)
		}
	}
	b.back(mut y)
	return []numeric.Jet{len: b.ng, init: numeric.Jet{
		v: b.x[index]
		d: b.x[index] * y[index]
	}}
}

// amounts is each group's sites, nᵍmᵍ, along one direction.
fn (a &Association) amounts(n []numeric.Jet) []numeric.Jet {
	return []numeric.Jet{len: a.groups.len, init: times(n[a.groups[index].comp], a.groups[index].m)}
}

// solve is X, one fraction per group, at (V, n) for the strengths delta (Δᵢⱼ, nc×nc,
// m³/mol), or why there's none.
pub fn (a &Association) solve(v f64, n []f64, delta []f64) ![]f64 {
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
	mut b := a.bonded(n)
	for l in a.links {
		b.put(l.g, l.h, numeric.constant(delta[l.i * nc + l.j] / v))
	}
	if !b.solve() {
		return refuse('association', 'X = ${b.x} misses the mass action law at V = ${v}, n = ${n}')
	}
	return b.x
}
