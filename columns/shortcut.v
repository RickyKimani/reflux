// Module columns is M7's: distillation, absorption and stripping columns.
// This file is the shortcut column (D4): Fenske's minimum stages,
// Underwood's minimum reflux, Molokanov et al.'s fit of Gilliland's
// correlation for the stages at a reflux, Kirkbride's feed stage, and the
// non-keys' distribution by Fenske. The formulas on relative volatilities
// come first, as pure functions; `shortcut` puts a fluid's α's under them.
module columns

import flash
import math
import numeric
import thermo

// ShortcutError is a shortcut column refused, with why.
pub struct ShortcutError {
	Error
pub:
	reason string
}

// msg is the reason.
pub fn (e ShortcutError) msg() string {
	return e.reason
}

fn refuse(reason string) IError {
	return ShortcutError{
		reason: reason
	}
}

// fenske_n_min is Fenske's minimum stages, at total reflux, from the keys'
// splits and their relative volatility α_LK,HK:
//
//     N_min = ln[(d_LK/b_LK)(b_HK/d_HK)] / ln α_LK,HK.
pub fn fenske_n_min(alpha_lk_hk f64, d_lk f64, b_lk f64, d_hk f64, b_hk f64) !f64 {
	if !(alpha_lk_hk > 1.0) || !math.is_finite(alpha_lk_hk) {
		return refuse('the light key is not more volatile than the heavy key: α_LK,HK = ${alpha_lk_hk}')
	}
	if !(d_lk > 0.0) || !(b_lk > 0.0) || !(d_hk > 0.0) || !(b_hk > 0.0) {
		return refuse('each key must leave in both products: d_LK ${d_lk}, b_LK ${b_lk}, d_HK ${d_hk}, b_HK ${b_hk}')
	}
	sep := (d_lk / b_lk) * (b_hk / d_hk)
	if !(sep > 1.0) {
		return refuse('the light key must be split towards the distillate more than the heavy key is')
	}
	return math.log(sep) / math.log(alpha_lk_hk)
}

// total_reflux_split is each component's distillate and bottoms flows at
// total reflux, by Fenske from the heavy key's split (Seader, Henley and
// Roper, (9-15) and (9-16)): with r = (d_HK/b_HK)·α_i,HK^N_min,
//
//     d_i = f_i·r/(1 + r),   b_i = f_i/(1 + r),
//
// both computed directly, so a trace's small one keeps its digits.
pub fn total_reflux_split(alpha []f64, feed []f64, hk int, d_hk f64, b_hk f64, n_min f64) ([]f64, []f64) {
	mut d := []f64{len: feed.len}
	mut b := []f64{len: feed.len}
	for i, f in feed {
		if f == 0.0 {
			continue
		}
		r := d_hk / b_hk * math.pow(alpha[i] / alpha[hk], n_min)
		d[i] = f * (r / (1.0 + r))
		b[i] = f / (1.0 + r)
	}
	return d, b
}

// Underwood is a minimum reflux by Underwood's equations, at constant
// relative volatility and constant molar overflow:
//
//     Σᵢ αᵢzᵢ/(αᵢ − θ) = 1 − q,      Σᵢ αᵢdᵢ/(αᵢ − θₖ) = V_min,
//
// the second for each root θₖ of the first between the α's of the
// components that distribute at minimum reflux.
pub struct Underwood {
pub:
	roots        []f64 // the θₖ used, in falling order
	distributing []int // the components that distribute: the keys, any between them, and the non-keys found to
	d            []f64 // each component's distillate flow at minimum reflux
	d_total      f64   // D at minimum reflux
	v_min        f64   // the rectifying section's vapour
	r_min        f64   // L_min/D = V_min/D − 1
}

// UnderwoodFeed is the first equation, g(θ) = Σαᵢzᵢ/(αᵢ − θ) − (1 − q),
// for brent.
struct UnderwoodFeed {
	alpha []f64
	z     []f64
	q     f64
}

fn (u UnderwoodFeed) at(theta f64) !f64 {
	mut s := 0.0
	for i, a in u.alpha {
		if u.z[i] != 0.0 {
			s += a * u.z[i] / (a - theta)
		}
	}
	return s - (1.0 - u.q)
}

// underwood_root is the first equation's root between two adjacent α's,
// lo < hi. g rises from −∞ just above lo to +∞ just below hi, so the root
// is unique; the bracket's ends are found by halving towards each pole,
// since a trace component's root lies within its z of the pole.
pub fn underwood_root(alpha []f64, z []f64, q f64, lo f64, hi f64) !f64 {
	g := UnderwoodFeed{alpha, z, q}
	mut a := 0.5 * (lo + hi)
	for g.at(a)! >= 0.0 {
		next := lo + 0.5 * (a - lo)
		if next <= lo || next >= a {
			return refuse('no Underwood root between ${lo} and ${hi}: g stays non-negative')
		}
		a = next
	}
	mut b := 0.5 * (lo + hi)
	for g.at(b)! <= 0.0 {
		next := hi - 0.5 * (hi - b)
		if next >= hi || next <= b {
			return refuse('no Underwood root between ${lo} and ${hi}: g stays non-positive')
		}
		b = next
	}
	return numeric.brent(g, a, b)!.x
}

// underwood is the minimum reflux for the keys' given distillate flows.
// Which non-keys distribute is found as Shiras et al. suggest: the keys
// and any component between them distribute; the next non-key out on each
// side is tried, with one more root and its distillate flow unknown, and
// kept while that flow comes out strictly between 0 and its feed; one that
// doesn't leaves wholly in its product, and no further one on that side
// distributes. feed is in mol/s, q the feed's liquid fraction as its
// enthalpy gives it.
pub fn underwood(alpha []f64, feed []f64, q f64, lk int, hk int, d_lk f64, d_hk f64) !Underwood {
	nc := feed.len
	if alpha.len != nc {
		return refuse('${alpha.len} relative volatilities for ${nc} components')
	}
	if lk == hk || lk < 0 || hk < 0 || lk >= nc || hk >= nc {
		return refuse('the keys must be two different components')
	}
	if !(alpha[lk] > alpha[hk]) {
		return refuse('the light key is not more volatile than the heavy key: α ${alpha[lk]} against ${alpha[hk]}')
	}
	ftot := sum(feed)
	z := feed.map(it / ftot)
	// The components present, by falling α; α's must differ.
	mut order := []int{}
	for i in 0 .. nc {
		if feed[i] > 0.0 {
			order << i
		}
	}
	for x in 0 .. order.len {
		for y in x + 1 .. order.len {
			if alpha[order[y]] > alpha[order[x]] {
				order[x], order[y] = order[y], order[x]
			}
		}
	}
	for k in 1 .. order.len {
		if alpha[order[k]] == alpha[order[k - 1]] {
			return refuse("components ${order[k - 1]} and ${order[k]} have the same α, ${alpha[order[k]]}: Underwood can't split them")
		}
	}
	pos_lk := order.index(lk)
	pos_hk := order.index(hk)
	if pos_lk < 0 || pos_hk < 0 {
		return refuse('both keys must be in the feed')
	}
	mut first := pos_lk
	mut last := pos_hk
	mut best := underwood_set(alpha, feed, z, q, order, first, last, lk, hk, d_lk, d_hk)!
	// Lighter non-keys, then heavier ones, while they distribute.
	for first > 0 {
		trial := underwood_set(alpha, feed, z, q, order, first - 1, last, lk, hk, d_lk,
			d_hk)!
		i := order[first - 1]
		if trial.d[i] > 0.0 && trial.d[i] < feed[i] {
			best = trial
			first--
		} else {
			break
		}
	}
	for last < order.len - 1 {
		trial := underwood_set(alpha, feed, z, q, order, first, last + 1, lk, hk, d_lk,
			d_hk)!
		i := order[last + 1]
		if trial.d[i] > 0.0 && trial.d[i] < feed[i] {
			best = trial
			last++
		} else {
			break
		}
	}
	return best
}

// underwood_set solves the second equation with order[first..last]
// distributing: a root between each adjacent pair of their α's, V_min and
// the distillate flows of the distributing non-keys unknown. Components
// lighter than the set leave wholly in the distillate, heavier wholly in
// the bottoms.
fn underwood_set(alpha []f64, feed []f64, z []f64, q f64, order []int, first int, last int, lk int, hk int, d_lk f64, d_hk f64) !Underwood {
	nc := feed.len
	mut d := []f64{len: nc}
	mut unknown := []int{}
	for k, i in order {
		if k < first {
			d[i] = feed[i]
		} else if k > last {
			d[i] = 0.0
		} else if i == lk {
			d[i] = d_lk
		} else if i == hk {
			d[i] = d_hk
		} else {
			unknown << i
		}
	}
	mut roots := []f64{}
	for k in first .. last {
		roots << underwood_root(alpha, z, q, alpha[order[k + 1]], alpha[order[k]])!
	}
	// Unknowns [V_min, d of each distributing non-key], one equation a root:
	// Σ_unknown αⱼ/(αⱼ − θ)·dⱼ − V_min = −Σ_known αᵢdᵢ/(αᵢ − θ).
	m := roots.len
	mut a := []f64{len: m * m}
	mut rhs := []f64{len: m}
	for r, theta in roots {
		a[r * m] = -1.0
		for c, j in unknown {
			a[r * m + 1 + c] = alpha[j] / (alpha[j] - theta)
		}
		mut s := 0.0
		for i in order {
			if i !in unknown {
				s += alpha[i] * d[i] / (alpha[i] - theta)
			}
		}
		rhs[r] = -s
	}
	x := numeric.lu_factor(a, m)!.solve(rhs)!
	for c, j in unknown {
		d[j] = x[1 + c]
	}
	v := x[0]
	dt := sum(d)
	return Underwood{
		roots:        roots
		distributing: order[first..last + 1].clone()
		d:            d
		d_total:      dt
		v_min:        v
		r_min:        v / dt - 1.0
	}
}

// molokanov is Molokanov et al.'s (1972) fit of Gilliland's correlation,
// Y = (N − N_min)/(N + 1) from X = (R − R_min)/(R + 1):
//
//     Y = 1 − exp[(1 + 54.4X)/(11 + 117.2X)·(X − 1)/√X],
//
// written with expm1 so that Y keeps its digits as X → 1. It runs from
// Y → 1 as X → 0 to Y = 0 at X = 1.
pub fn molokanov(x f64) f64 {
	return -math.expm1((1.0 + 54.4 * x) / (11.0 + 117.2 * x) * (x - 1.0) / math.sqrt(x))
}

// gilliland_stages is N from N_min and Gilliland's ordinate Y:
// N = (N_min + Y)/(1 − Y).
pub fn gilliland_stages(n_min f64, y f64) f64 {
	return (n_min + y) / (1.0 - y)
}

// kirkbride is Kirkbride's (1944) ratio of the stages above the feed to
// those below it:
//
//     N_R/N_S = [(z_HK/z_LK)(x_LK,B/x_HK,D)²(B/D)]^0.206.
pub fn kirkbride(z_hk f64, z_lk f64, x_lk_b f64, x_hk_d f64, b f64, d f64) f64 {
	s := x_lk_b / x_hk_d
	return math.pow(z_hk / z_lk * s * s * (b / d), 0.206)
}

// ShortcutCondenser is the shortcut column's condenser: total, its
// distillate a liquid at its bubble point, or partial, a vapour at its dew
// point.
pub enum ShortcutCondenser {
	total
	partial
}

// ShortcutSpec is what D4 asks of a shortcut column.
pub struct ShortcutSpec {
pub:
	light_key int // a component's index in the fluid
	heavy_key int
	// the fractions of each key's feed that leave in the distillate:
	// 0 < hk_recovery < lk_recovery < 1
	lk_recovery f64
	hk_recovery f64
	// R/R_min, above 1; or, with reflux_factor 0, R itself
	reflux_factor f64
	reflux_ratio  f64
	pressure      f64 // Pa, throughout
	condenser     ShortcutCondenser
}

// Shortcut is a shortcut column's design.
pub struct Shortcut {
pub:
	// α of each component over the heavy key: the geometric mean of the
	// top's and the bottom's (D4), 0 for a component not in the feed
	alpha        []f64
	alpha_top    []f64
	alpha_bottom []f64
	iterations   int // of the α's against the products' distribution
	q            f64 // the feed's liquid fraction, by its enthalpy
	n_min        f64
	underwood    Underwood
	r_min        f64
	r            f64
	x            f64 // Gilliland's abscissa, (R − R_min)/(R + 1)
	y            f64 // Molokanov's ordinate
	n            f64 // equilibrium stages, a partial reboiler's among them, a total condenser not
	n_rect       f64 // Kirkbride's stages above the feed, N_R
	n_strip      f64 // and below it, N_S, with N_R + N_S = N
	feed_stage   int // D3's numbering: from 1 at the top, a total condenser stage 1
	// the products, at total reflux's distribution (Fenske's), mol/s
	distillate []f64
	bottoms    []f64
	t_top      f64 // the distillate's bubble point (dew point, partial)
	t_bottom   f64 // the bottoms' bubble point
	// condenser_duty is negative: it condenses (R + 1)·D of vapour of the
	// distillate's composition (R·D for a partial condenser). The reboiler
	// closes the column's energy balance.
	condenser_duty f64 // W
	reboiler_duty  f64 // W
}

// shortcut designs a shortcut column for a feed of the given component
// flows (mol/s) and total enthalpy (W), on the fluid's model (D4).
//
// The α's are iterated with the products: from the K-values at the feed's
// bubble point, Fenske's N_min and distribution give products, whose bubble
// (or dew) points give new α's, until the distillate's flows move by less
// than 1e-13 of the feed. Underwood's minimum reflux takes those α's and
// the feed's q.
pub fn shortcut(fluid thermo.Fluid, feed []f64, feed_h f64, spec ShortcutSpec) !Shortcut {
	model := fluid.model
	nc := model.components().len
	if feed.len != nc {
		return refuse('${feed.len} feed flows for ${nc} components')
	}
	lk, hk := spec.light_key, spec.heavy_key
	if lk == hk || lk < 0 || hk < 0 || lk >= nc || hk >= nc {
		return refuse('the keys must be two different components of the fluid')
	}
	if !(feed[lk] > 0.0) || !(feed[hk] > 0.0) {
		return refuse('both keys must be in the feed')
	}
	if !(spec.hk_recovery > 0.0) || !(spec.lk_recovery < 1.0) || !(spec.hk_recovery < spec.lk_recovery) {
		return refuse("the keys' recoveries in the distillate must have 0 < heavy key's (${spec.hk_recovery}) < light key's (${spec.lk_recovery}) < 1")
	}
	if !(spec.pressure > 0.0) {
		return refuse('the pressure must be positive')
	}
	if spec.reflux_factor != 0.0 && !(spec.reflux_factor > 1.0) {
		return refuse('the reflux over the least, R/R_min, must be above 1, not ${spec.reflux_factor}')
	}
	ftot := sum(feed)
	z := feed.map(it / ftot)
	p := spec.pressure
	d_lk := spec.lk_recovery * feed[lk]
	b_lk := feed[lk] - d_lk
	d_hk := spec.hk_recovery * feed[hk]
	b_hk := feed[hk] - d_hk
	// The first α's: the K-values at the feed's bubble point.
	start := flash.pvf(model, p, 0.0, z)!
	mut alpha := relative(k_values(start), feed, hk)
	mut alpha_top := alpha.clone()
	mut alpha_bottom := alpha.clone()
	mut d := []f64{}
	mut b := []f64{}
	mut n_min := 0.0
	mut iterations := 0
	mut converged := false
	for iterations < 100 {
		iterations++
		n_min = fenske_n_min(alpha[lk] / alpha[hk], d_lk, b_lk, d_hk, b_hk)!
		dn, bn := total_reflux_split(alpha, feed, hk, d_hk, b_hk, n_min)
		mut dd := dn.clone()
		mut bb := bn.clone()
		dd[lk], bb[lk], dd[hk], bb[hk] = d_lk, b_lk, d_hk, b_hk
		mut moved := 0.0
		if d.len == nc {
			for i in 0 .. nc {
				moved = math.max(moved, math.abs(dd[i] - d[i]))
			}
		} else {
			moved = math.inf(1)
		}
		d, b = dd.clone(), bb.clone()
		if moved <= 1e-13 * ftot {
			converged = true
			break
		}
		top := top_point(model, p, d, spec.condenser)!
		bottom := flash.pvf(model, p, 0.0, normalised(b))!
		alpha_top = relative(k_values(top), feed, hk)
		alpha_bottom = relative(k_values(bottom), feed, hk)
		for i in 0 .. nc {
			alpha[i] = if feed[i] > 0.0 { math.sqrt(alpha_top[i] * alpha_bottom[i]) } else { 0.0 }
		}
	}
	if !converged {
		return refuse("the α's and the products' distribution didn't settle in 100 iterations")
	}
	// q from the feed's enthalpy against its bubble and dew points.
	bub := flash.pvf(model, p, 0.0, z)!
	dew := flash.pvf(model, p, 1.0, z)!
	h_bub := fluid.props(bub.phases[1].state).h
	h_dew := fluid.props(dew.phases[0].state).h
	q := (h_dew - feed_h / ftot) / (h_dew - h_bub)
	uw := underwood(alpha, feed, q, lk, hk, d_lk, d_hk)!
	if !(uw.r_min > 0.0) {
		return refuse("Underwood's minimum reflux is ${uw.r_min}: the split needs no reflux, which a shortcut column can't design")
	}
	r := if spec.reflux_factor != 0.0 { spec.reflux_factor * uw.r_min } else { spec.reflux_ratio }
	if !(r > uw.r_min) {
		return refuse('the reflux ratio ${r} is not above the minimum, ${uw.r_min}')
	}
	x := (r - uw.r_min) / (r + 1.0)
	y := molokanov(x)
	n := gilliland_stages(n_min, y)
	dt := sum(d)
	bt := sum(b)
	ratio := kirkbride(z[hk], z[lk], b[lk] / bt, d[hk] / dt, bt, dt)
	n_rect := n * ratio / (1.0 + ratio)
	feed_stage := int(math.round(n_rect)) + 1 + (if spec.condenser == .total { 1 } else { 0 })
	// The products' states and the duties.
	top := top_point(model, p, d, spec.condenser)!
	bottom := flash.pvf(model, p, 0.0, normalised(b))!
	h_b := fluid.props(bottom.phases[1].state).h
	xd := normalised(d)
	liq_d := flash.pvf(model, p, 0.0, xd)!
	vap_d := flash.pvf(model, p, 1.0, xd)!
	latent := fluid.props(liq_d.phases[1].state).h - fluid.props(vap_d.phases[0].state).h
	qc := (if spec.condenser == .total { r + 1.0 } else { r }) * dt * latent
	h_d := if spec.condenser == .total {
		fluid.props(liq_d.phases[1].state).h
	} else {
		fluid.props(vap_d.phases[0].state).h
	}
	qr := dt * h_d + bt * h_b - feed_h - qc
	return Shortcut{
		alpha:          alpha
		alpha_top:      alpha_top
		alpha_bottom:   alpha_bottom
		iterations:     iterations
		q:              q
		n_min:          n_min
		underwood:      uw
		r_min:          uw.r_min
		r:              r
		x:              x
		y:              y
		n:              n
		n_rect:         n_rect
		n_strip:        n - n_rect
		feed_stage:     feed_stage
		distillate:     d
		bottoms:        b
		t_top:          top.t
		t_bottom:       bottom.t
		condenser_duty: qc
		reboiler_duty:  qr
	}
}

// top_point is the distillate's bubble point, or its dew point from a
// partial condenser.
fn top_point(model thermo.PhaseModel, p f64, d []f64, condenser ShortcutCondenser) !flash.FlashResult {
	beta := if condenser == .total { 0.0 } else { 1.0 }
	return flash.pvf(model, p, beta, normalised(d))!
}

// k_values is each component's K at a bubble or dew point, φᴸ/φⱽ from the
// two phases' ln φ, so that a trace has its K as a major one does.
fn k_values(r flash.FlashResult) []f64 {
	vap := r.phases[0].state.ln_phi
	liq := r.phases[1].state.ln_phi
	return []f64{len: vap.len, init: math.exp(liq[index] - vap[index])}
}

// relative is each K over the heavy key's, 0 for a component not fed.
fn relative(k []f64, feed []f64, hk int) []f64 {
	return []f64{len: k.len, init: if feed[index] > 0.0 { k[index] / k[hk] } else { 0.0 }}
}

fn normalised(n []f64) []f64 {
	s := sum(n)
	return n.map(it / s)
}

fn sum(a []f64) f64 {
	mut s := 0.0
	for v in a {
		s += v
	}
	return s
}
