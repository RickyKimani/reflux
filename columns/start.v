module columns

import expr
import flash
import math
import numeric
import thermo

// D8's start, as amended in step 0.
// - A column with a condenser and a reboiler: the products' estimated
//   compositions (a sharp split by K, keeping 1e-4 of each component's
//   share of the feed), each stage's liquid linear between them at its
//   bubble point, its vapour the bubble point's; the flows by constant molar
//   overflow from the reflux.
// - Any other column (an absorber, a stripper, one end alone): the flows by
//   constant molar overflow from the feeds, T linear between the feeds' (by
//   their PH flashes), and each component's flows from its balances at
//   constant K, a tridiagonal system per component, as Kremser's estimate
//   generalises.
// The products' flows and the reflux come from the file's estimates first,
// then from specs that fix them outright (distillate.F = 40 mol/s), then
// from defaults. The border's duties are the energy balances' at the start.

// simple_specs is what each spec of the form name = constant (either way
// round) fixes: the name, and its value in SI.
fn (col &Column) simple_specs() map[string]f64 {
	mut out := map[string]f64{}
	sp := col.specs
	zero := []f64{len: sp.slots.len}
	for s in sp.specs {
		mut lu := []int{}
		mut ru := []int{}
		slots_in(s.equation.lhs, s.equation.lhs.root, mut lu)
		slots_in(s.equation.rhs, s.equation.rhs.root, mut ru)
		if lu.len == 1 && ru.len == 0 {
			out[sp.slot_name(lu[0])] = s.equation.rhs.eval(&sp.defs, zero)
		} else if ru.len == 1 && lu.len == 0 {
			out[sp.slot_name(ru[0])] = s.equation.lhs.eval(&sp.defs, zero)
		}
	}
	return out
}

// slots_in adds to out each of the column's names that node i of e reads,
// once (a column's specs have no definitions).
fn slots_in(e expr.Expr, i int, mut out []int) {
	n := e.nodes[i]
	match n.kind {
		.var, .member {
			if n.index !in out {
				out << n.index
			}
		}
		.neg, .call, .reading, .scaled {
			slots_in(e, n.a, mut out)
		}
		.add, .sub, .mul, .div, .pow {
			slots_in(e, n.a, mut out)
			slots_in(e, n.b, mut out)
		}
		.num, .constant, .def {}
	}
}

// FeedState is a feed at its stage's pressure: its T and liquid fraction,
// by a PH flash.
struct FeedState {
	stage int
	flows []f64 // active components
	total f64
	t     f64
	q     f64
}

fn (col &Column) feed_states() ![]FeedState {
	mut out := []FeedState{}
	for f in col.config.feeds {
		j := f.stage - 1
		flows := col.active.map(f.flows[it])
		total := sum(flows)
		if total == 0.0 {
			continue
		}
		z := col.full(flows.map(it / total))
		r := flash.ph(col.fluid, col.p[j], f.h / total, z) or {
			// A feed the flash can't take is one phase, vapour, if a vapour
			// has its enthalpy: air with no water in it, whose nitrogen has
			// no solvent for its Henry's-law constant, has no liquid.
			t := col.vapour_t(j, f.h / total, z) or {
				return MeshError{
					stage:  f.stage
					reason: "feed ${f.name} has no state at its stage's pressure and its enthalpy: ${err.msg()}"
				}
			}
			out << FeedState{
				stage: j
				flows: flows
				total: total
				t:     t
				q:     0.0
			}
			continue
		}
		out << FeedState{
			stage: j
			flows: flows
			total: total
			t:     r.t
			q:     1.0 - r.beta
		}
	}
	return out
}

// VapourGap is a vapour's molar H at T less h, over RT, for Brent.
struct VapourGap {
	col &Column
	j   int
	h   f64
	z   []f64
}

fn (g VapourGap) at(t f64) !f64 {
	st := g.col.fluid.model.phase(t, g.col.p[g.j], g.z, .vapor)!
	return (g.col.fluid.props(st).h - g.h) / (thermo.r_gas * t)
}

// vapour_t is the T at which a vapour of composition z has the molar
// enthalpy h at stage j's pressure.
fn (col &Column) vapour_t(j int, h f64, z []f64) !f64 {
	g := VapourGap{col, j, h, z}
	mut lo := 200.0
	mut hi := 400.0
	for _ in 0 .. 20 {
		if g.at(lo)! < 0.0 {
			break
		}
		lo /= 1.25
	}
	for _ in 0 .. 20 {
		if g.at(hi)! > 0.0 {
			break
		}
		hi *= 1.25
	}
	return numeric.brent(g, lo, hi, ftol: 1e-12)!.x
}

// k_ratios is each active component's K at (T, P) between a liquid of
// composition xl and a vapour of composition yv, from the model.
fn (col &Column) k_ratios(j int, t f64, xl []f64, yv []f64) ![]f64 {
	ls := col.fluid.model.phase(t, col.p[j], col.full(xl), .liquid)!
	vs := col.fluid.model.phase(t, col.p[j], col.full(yv), .vapor)!
	return col.active.map(math.exp(ls.ln_phi[it] - vs.ln_phi[it]))
}

// StartKind is which of D8's starts a column with a condenser and a
// reboiler takes (D8 as amended in step 12): its products' profile, each
// stage's liquid linear between the products' at its bubble point; or a T
// linear between the products' ends, each component's flows from its
// balances at constant K there. A column without both ends has one start.
pub enum StartKind {
	products
	linear_t
}

// str is the start's name, as a method's text gives it.
pub fn (k StartKind) str() string {
	return match k {
		.products { "products'" }
		.linear_t { 'linear-T' }
	}
}

// start is D8's start: (x, u).
pub fn (col &Column) start() !([]f64, []f64) {
	return col.start_as(.products)
}

// start_as is D8's start of the kind given.
pub fn (col &Column) start_as(kind StartKind) !([]f64, []f64) {
	feeds := col.feed_states()!
	cond := col.config.condenser
	reb := col.config.reboiler
	mut x := []f64{len: col.nvar}
	mut u := []f64{len: col.nb}
	if cond != .none && reb != .none {
		col.distillation_start(feeds, mut x, mut u)!
		if kind == .linear_t {
			col.linear_t_start(feeds, mut x, mut u)!
		}
	} else {
		col.tridiagonal_start(feeds, mut x, mut u)!
	}
	// The duties: each end's energy balance with no duty (a total
	// condenser's is the border's first row).
	f, g := col.rows(x, u)!
	if col.qc >= 0 {
		u[col.qc] = if col.incipient(0) {
			g[0] * col.href
		} else {
			f[col.offsets[0] + 2 * col.c] * col.href
		}
	}
	if col.qr >= 0 {
		u[col.qr] = f[col.offsets[col.n - 1] + 2 * col.c] * col.href
	}
	return x, u
}

// top_and_reflux is the start's top product flow (everything leaving the
// top), its liquid part, and the reflux ratio.
fn (col &Column) top_and_reflux(feeds []FeedState, kf []f64) (f64, f64, f64) {
	est := col.config.estimates
	ss := col.simple_specs()
	ftot := col.fref
	mut d := est.distillate
	if d == 0.0 {
		dl := ss['distillate.F'] or { 0.0 }
		dv := ss['vapour.F'] or { 0.0 }
		if dl + dv > 0.0 && (col.config.condenser != .partial_mixed || (dl > 0.0 && dv > 0.0)) {
			d = dl + dv
		}
	}
	if d == 0.0 {
		b := if est.bottoms > 0.0 { est.bottoms } else { ss['bottoms.F'] or { 0.0 } }
		if b > 0.0 && b < ftot {
			d = ftot - b
		}
	}
	if d == 0.0 {
		d = col.top_by_balance()
	}
	if d == 0.0 {
		// The components that boil off first, by K at the feeds' bubble
		// point; half the feeds if that's nearly none or all.
		for k in 0 .. col.c {
			if kf[k] >= 1.0 {
				mut fk := 0.0
				for fs in feeds {
					fk += fs.flows[k]
				}
				d += fk
			}
		}
		if d < 0.05 * ftot || d > 0.95 * ftot {
			d = 0.5 * ftot
		}
	}
	mut liquid := 0.0
	match col.config.condenser {
		.total {
			liquid = d
		}
		.partial_mixed {
			dv := ss['vapour.F'] or { 0.5 * d }
			liquid = math.max(d - dv, 0.05 * d)
		}
		else {}
	}
	mut r := est.reflux_ratio
	if r == 0.0 {
		r = ss['reflux_ratio'] or { 0.0 }
	}
	if r == 0.0 {
		if rb := ss['boilup_ratio'] {
			// The vapour from the reboiler, rb·B, and the feeds' vapour
			// mostly reach the top.
			mut vfeed := 0.0
			for fs in feeds {
				vfeed += (1.0 - fs.q) * fs.total
			}
			r = math.max((rb * (ftot - d) + vfeed) / d - 1.0, 0.2)
		}
	}
	if r == 0.0 {
		r = 2.0
	}
	return d, liquid, r
}

// fixed_by_specs is what each spec of the form name = an expression in
// constants and the feeds' names fixes (bottoms.n[A] = 0.002*feeds.n[A],
// distillate.x[A] = 0.99), by its slot: the feeds' names known at the start.
fn (col &Column) fixed_by_specs() map[int]f64 {
	sp := col.specs
	mut known := []f64{len: sp.slots.len}
	for i, sl in sp.slots {
		if sl.kind == .feeds_f {
			known[i] = col.fref
		} else if sl.kind == .feeds_n {
			for f in col.config.feeds {
				known[i] += f.flows[sl.comp]
			}
		}
	}
	feedish := fn [sp] (i int) bool {
		return sp.slots[i].kind in [.feeds_f, .feeds_n]
	}
	mut out := map[int]f64{}
	for s in sp.specs {
		for side in [0, 1] {
			e := if side == 0 { s.equation.lhs } else { s.equation.rhs }
			other := if side == 0 { s.equation.rhs } else { s.equation.lhs }
			root := e.nodes[e.root]
			if root.kind !in [.var, .member] || feedish(root.index) {
				continue
			}
			mut os := []int{}
			slots_in(other, other.root, mut os)
			if os.all(feedish(it)) {
				out[root.index] = other.eval(&sp.defs, known)
			}
		}
	}
	return out
}

// top_by_balance is the top product's flow where two specs fix it by a
// balance on one component (D8): its mole fraction in a product with its
// flow in that product (F = n/x) or in the other (F = (fed − n)/x), as
// Wankat's 7D3, distillate.x[methanol] = 0.99 and bottoms.n[methanol] =
// 0.002*feeds.n[methanol], whose D the K values put far off. 0 where none
// does, or the column has more than its top and its bottoms.
fn (col &Column) top_by_balance() f64 {
	defs := col.product_defs()
	if defs.len != 2 {
		return 0.0
	}
	vals := col.fixed_by_specs()
	sp := col.specs
	mut fed := []f64{len: col.nc}
	for f in col.config.feeds {
		for i in 0 .. col.nc {
			fed[i] += f.flows[i]
		}
	}
	for ix, px in vals {
		sx := sp.slots[ix]
		if sx.kind != .product_x {
			continue
		}
		for in_, n in vals {
			sn := sp.slots[in_]
			if sn.kind != .product_n || sn.comp != sx.comp {
				continue
			}
			f := if sn.product == sx.product { n / px } else { (fed[sx.comp] - n) / px }
			top := if defs[sx.product].stage == 0 { f } else { col.fref - f }
			if top > 0.0 && top < col.fref {
				return top
			}
		}
	}
	return 0.0
}

// feed_k is each active component's K at the feeds' bubble point, at the
// middle stage's pressure, for the sharp split.
fn (col &Column) feed_k(feeds []FeedState) ![]f64 {
	mut z := []f64{len: col.c}
	for fs in feeds {
		for k in 0 .. col.c {
			z[k] += fs.flows[k] / col.fref
		}
	}
	j := col.n / 2
	b := flash.pvf(col.fluid.model, col.p[j], 0.0, col.full(z))!
	ls := b.phases[1].state.ln_phi
	vs := b.phases[0].state.ln_phi
	return col.active.map(math.exp(ls[it] - vs[it]))
}

// draw_guess is the start's guess at stage j's free draw of its liquid (or
// vapour): a rate, from a spec of its flow (side.F = 3 mol/s), or else a
// ratio to the phase flowing on, 0.1. (0, 0) if there's none.
fn (col &Column) draw_guess(ss map[string]f64, j int, liquid bool) (f64, f64) {
	for d in col.config.draws {
		if d.stage - 1 == j && (d.phase == .liquid) == liquid && d.rate == 0.0
			&& d.fraction == 0.0 {
			f := ss['${d.name}.F'] or { 0.0 }
			return if f > 0.0 { f, 0.0 } else { 0.0, 0.1 }
		}
	}
	return 0.0, 0.0
}

// draw_ratios sets each free draw's ratio in u from its guess and the
// flows flowing on, ls and vs.
fn (col &Column) draw_ratios(ls []f64, vs []f64, mut u []f64) {
	ss := col.simple_specs()
	for j in 0 .. col.n {
		if col.liq_free[j] >= 0 && col.liq_free[j] != col.sb {
			rate, ratio := col.draw_guess(ss, j, true)
			u[col.liq_free[j]] = if rate > 0.0 { rate / ls[j] } else { ratio }
		}
		if col.vap_free[j] >= 0 {
			rate, ratio := col.draw_guess(ss, j, false)
			u[col.vap_free[j]] = if rate > 0.0 { rate / vs[j] } else { ratio }
		}
	}
}

// cmo_flows is each stage's liquid and vapour flows by constant molar
// overflow, from the reflux L_r flowing down from the top and the boil-up
// V_b rising from the bottom, the feeds split by their q, and the draws
// (a free draw's by its guess).
fn (col &Column) cmo_flows(feeds []FeedState, l_r f64, v_b f64) ([]f64, []f64) {
	ss := col.simple_specs()
	n := col.n
	mut lf := []f64{len: n} // liquid feed onto each stage
	mut vf := []f64{len: n}
	for fs in feeds {
		lf[fs.stage] += fs.q * fs.total
		vf[fs.stage] += (1.0 - fs.q) * fs.total
	}
	mut l := []f64{len: n}
	mut acc := l_r
	for j in 0 .. n {
		acc += lf[j]
		mut rate, mut ratio := col.liq_rate[j], col.liq_s[j]
		if col.liq_free[j] >= 0 && col.liq_free[j] != col.sb {
			rate, ratio = col.draw_guess(ss, j, true)
		}
		l[j] = (acc - rate) / (1.0 + ratio)
		acc = l[j]
	}
	mut v := []f64{len: n}
	acc = v_b
	for j := n - 1; j >= 0; j-- {
		acc += vf[j]
		mut rate, mut ratio := col.vap_rate[j], col.vap_s[j]
		if col.vap_free[j] >= 0 {
			rate, ratio = col.draw_guess(ss, j, false)
		}
		v[j] = (acc - rate) / (1.0 + ratio)
		acc = v[j]
	}
	floor := 1e-3 * col.fref
	return l.map(math.max(it, floor)), v.map(math.max(it, floor))
}

fn (col &Column) distillation_start(feeds []FeedState, mut x []f64, mut u []f64) ! {
	c := col.c
	n := col.n
	kf := col.feed_k(feeds)!
	d, dl, r := col.top_and_reflux(feeds, kf)
	ftot := col.fref
	b := ftot - d
	// The products' compositions: a sharp split by K, with 1e-4 of each.
	mut feed := []f64{len: c}
	for fs in feeds {
		for k in 0 .. c {
			feed[k] += fs.flows[k]
		}
	}
	mut order := []int{len: c, init: index}
	for a in 0 .. c {
		for q in a + 1 .. c {
			if kf[order[q]] > kf[order[a]] {
				order[a], order[q] = order[q], order[a]
			}
		}
	}
	mut dist := []f64{len: c}
	mut left := d * (1.0 - 1e-4)
	for k in order {
		take := math.min(left, feed[k] * (1.0 - 1e-4))
		dist[k] = take + 1e-4 * d * feed[k] / ftot
		left -= take
	}
	bott := []f64{len: c, init: math.max(feed[index] - dist[index], 1e-4 * b * feed[index] / ftot)}
	xd := dist.map(it / sum(dist))
	xb := bott.map(it / sum(bott))
	// The flows: the reflux down from the top; the vapour up from the
	// bottom such that the top's vapour is L₀ + D.
	l0 := r * d
	mut vfeed := 0.0
	for fs in feeds {
		vfeed += (1.0 - fs.q) * fs.total
	}
	vb := math.max(l0 + d - vfeed, 1e-3 * ftot)
	ls, vs := col.cmo_flows(feeds, l0, vb)
	col.draw_ratios(ls, vs, mut u)
	est := col.config.estimates
	// Each stage's liquid, linear between the products', at its bubble
	// point, or at T linear between the estimates. A stage whose liquid has
	// no bubble point (one that would split, say) takes its T from its
	// neighbours' that have, linear between them, and its vapour by K there.
	mut xs := [][]f64{len: n}
	mut ts := []f64{len: n}
	mut ys := [][]f64{len: n}
	mut why := ''
	mut at := 0
	for j in 0 .. n {
		w := f64(j) / f64(math.max(n - 1, 1))
		xs[j] = []f64{len: c, init: (1.0 - w) * xd[index] + w * xb[index]}
		if est.t_top > 0.0 && est.t_bottom > 0.0 {
			ts[j] = est.t_top + (est.t_bottom - est.t_top) * w
			continue
		}
		bp := flash.pvf(col.fluid.model, col.p[j], 0.0, col.full(xs[j])) or {
			if why == '' {
				why = err.msg()
				at = j
			}
			continue
		}
		if bp.phases.len != 2 {
			continue
		}
		ts[j] = bp.t
		yv := bp.phases[0].state.n
		yy := col.active.map(yv[it])
		ys[j] = yy.map(it / sum(yy))
	}
	col.fill_t(mut ts) or {
		return MeshError{
			stage:  at + 1
			reason: 'no bubble point for the start: ${why}'
		}
	}
	for j in 0 .. n {
		xj := xs[j]
		t := ts[j]
		mut yj := ys[j]
		if yj.len == 0 {
			k := col.k_ratios(j, t, xj, xj)!
			yy := []f64{len: c, init: k[index] * xj[index]}
			yj = yy.map(it / sum(yy))
		}
		lj := if j == 0 { l0 } else { ls[j] }
		vj := if col.incipient(j) {
			lj
		} else if j == 0 {
			d - dl
		} else {
			vs[j]
		}
		lj_end := if j == n - 1 { b } else { lj }
		for k in 0 .. c {
			x[col.v_at(j, k)] = math.max(vj, 1e-3 * ftot) * yj[k]
			x[col.l_at(j, k)] = math.max(lj_end, 1e-3 * ftot) * xj[k]
		}
		x[col.t_at(j)] = t
	}
	if col.sb >= 0 {
		u[col.sb] = dl / l0
	}
}

// linear_t_start is D8's second start for a column with a condenser and a
// reboiler, from the products' profile (x, u) that distillation_start made:
// T linear from the top product's bubble point (its dew point at a partial
// condenser, between the two at a mixed one) to the bottoms', as Seader,
// Henley and Roper start the bubble-point method (§10.3.2), or between the
// file's estimates; each component's flows from its balances at constant K
// at those T, the flows by constant molar overflow. A wide-boiling column's
// stages are mostly near one product's composition, its T jumping within a
// stage or two of the other end, where the products' profile, its liquids
// linear between them, puts most stages near the lighter's bubble point.
fn (col &Column) linear_t_start(feeds []FeedState, mut x []f64, mut u []f64) ! {
	c := col.c
	n := col.n
	kf := col.feed_k(feeds)!
	d, _, r := col.top_and_reflux(feeds, kf)
	l0 := r * d
	mut vfeed := 0.0
	mut feed := [][]f64{len: n, init: []f64{len: c}}
	for fs in feeds {
		vfeed += (1.0 - fs.q) * fs.total
		for k in 0 .. c {
			feed[fs.stage][k] += fs.flows[k]
		}
	}
	vb := math.max(l0 + d - vfeed, 1e-3 * col.fref)
	ls, vs := col.cmo_flows(feeds, l0, vb)
	mut xs := [][]f64{len: n}
	mut ys := [][]f64{len: n}
	for j in 0 .. n {
		lj := x[col.l_at(j, 0)..col.l_at(j, 0) + c].clone()
		vj := x[col.v_at(j, 0)..col.v_at(j, 0) + c].clone()
		xs[j] = lj.map(it / sum(lj))
		ys[j] = vj.map(it / sum(vj))
	}
	// distillation_start's stage 1 is the top product's composition at its
	// bubble point (or the estimate), and stage n the bottoms'.
	mut t_top := x[col.t_at(0)]
	t_bot := x[col.t_at(n - 1)]
	est := col.config.estimates
	if !(est.t_top > 0.0 && est.t_bottom > 0.0) && col.config.condenser != .total {
		if dew := flash.pvf(col.fluid.model, col.p[0], 1.0, col.full(xs[0])) {
			t_top = if col.config.condenser == .partial_mixed {
				0.5 * (t_top + dew.t)
			} else {
				dew.t
			}
		}
	}
	mut ks := [][]f64{len: n}
	for j in 0 .. n {
		t := t_top + (t_bot - t_top) * f64(j) / f64(math.max(n - 1, 1))
		x[col.t_at(j)] = t
		ks[j] = col.k_ratios(j, t, xs[j], ys[j])!
	}
	col.balances_at_k(ks, ls, vs, feed, u, mut x)
}

// fill_t fills each T that's 0 linearly between its nearest neighbours
// that aren't, or as the nearest one at an end; it fails with none.
fn (col &Column) fill_t(mut ts []f64) ! {
	known := []int{len: ts.len, init: index}.filter(ts[it] > 0.0)
	if known.len == 0 {
		return error('no stage has a T')
	}
	for j in 0 .. ts.len {
		if ts[j] > 0.0 {
			continue
		}
		below := known.filter(it < j)
		above := known.filter(it > j)
		ts[j] = if below.len == 0 {
			ts[above[0]]
		} else if above.len == 0 {
			ts[below.last()]
		} else {
			a, b := below.last(), above[0]
			ts[a] + (ts[b] - ts[a]) * f64(j - a) / f64(b - a)
		}
	}
}

fn (col &Column) tridiagonal_start(feeds []FeedState, mut x []f64, mut u []f64) ! {
	c := col.c
	n := col.n
	ftot := col.fref
	est := col.config.estimates
	// T: linear between the topmost and bottommost feeds' T, or the
	// estimates.
	mut top := feeds[0]
	mut bot := feeds[0]
	for fs in feeds {
		if fs.stage < top.stage {
			top = fs
		}
		if fs.stage > bot.stage {
			bot = fs
		}
	}
	t_top := if est.t_top > 0.0 { est.t_top } else { top.t }
	t_bot := if est.t_bottom > 0.0 { est.t_bottom } else { bot.t }
	// The reflux and boil-up, at a condenser or a reboiler alone.
	ss := col.simple_specs()
	mut l_r := 0.0
	mut v_b := 0.0
	mut d := 0.0
	mut dl := 0.0
	if col.config.condenser != .none {
		kf := col.feed_k(feeds) or { []f64{len: c, init: 1.0} }
		dd, dll, r := col.top_and_reflux(feeds, kf)
		d, dl = dd, dll
		l_r = r * d
	}
	if col.config.reboiler != .none {
		b := if est.bottoms > 0.0 { est.bottoms } else { ss['bottoms.F'] or { 0.5 * ftot } }
		rb := ss['boilup_ratio'] or { 1.0 }
		v_b = rb * b
	}
	ls, vs := col.cmo_flows(feeds, l_r, v_b)
	col.draw_ratios(ls, vs, mut u)
	if col.sb >= 0 {
		u[col.sb] = dl / l_r
	}
	// The reference phases for K: the liquid feeds' and the vapour feeds'.
	mut xl := []f64{len: c}
	mut yv := []f64{len: c}
	for fs in feeds {
		for k in 0 .. c {
			xl[k] += fs.q * fs.flows[k]
			yv[k] += (1.0 - fs.q) * fs.flows[k]
		}
	}
	if sum(xl) <= 0.0 {
		xl = yv.clone()
	}
	if sum(yv) <= 0.0 {
		yv = xl.clone()
	}
	xl = xl.map(it / sum(xl))
	yv = yv.map(it / sum(yv))
	mut ts := []f64{len: n}
	mut xs := [][]f64{len: n, init: xl}
	mut ys := [][]f64{len: n, init: yv}
	for j in 0 .. n {
		w := f64(j) / f64(math.max(n - 1, 1))
		ts[j] = t_top + (t_bot - t_top) * w
	}
	mut feed := [][]f64{len: n, init: []f64{len: c}}
	for fs in feeds {
		for k in 0 .. c {
			feed[fs.stage][k] += fs.flows[k]
		}
	}
	// The bubble-point method's passes, without its energy balances: K at
	// each stage's T and phases; each component's balances at constant K;
	// then each stage's T at its liquid's bubble point, as every
	// equilibrium stage's is (kept where the model gives none). A reboiled
	// absorber's reboiler otherwise starts near its feeds' T, 120 K low,
	// and Newton wanders. Only with a condenser or a reboiler: an absorber's
	// light gas makes its stages wide-boiling, where the bubble-point method
	// fails (the sum-rates method's case), and its T is its feeds'.
	passes := if col.config.condenser == .none && col.config.reboiler == .none { 1 } else { 5 }
	mut settled := false
	for pass in 0 .. passes {
		mut ks := [][]f64{len: n}
		for j in 0 .. n {
			ks[j] = col.k_ratios(j, ts[j], xs[j], ys[j])!
		}
		col.balances_at_k(ks, ls, vs, feed, u, mut x)
		if settled || pass == passes - 1 {
			break
		}
		mut moved := 0.0
		for j in 0 .. n {
			lj := x[col.l_at(j, 0)..col.l_at(j, 0) + c].clone()
			xj := lj.map(it / sum(lj))
			bp := flash.pvf(col.fluid.model, col.p[j], 0.0, col.full(xj)) or { continue }
			moved = math.max(moved, math.abs(bp.t - ts[j]))
			ts[j] = bp.t
			xs[j] = xj
			yb := bp.phases[0].state.n
			yj := col.active.map(yb[it])
			ys[j] = yj.map(it / sum(yj))
		}
		settled = moved < 0.1
	}
	for j in 0 .. n {
		x[col.t_at(j)] = ts[j]
	}
	_ = d
}

// balances_at_k is each component's balances at constant K, vᵢⱼ = Sᵢⱼlᵢⱼ
// with Sᵢⱼ = KᵢⱼVⱼ/Lⱼ, by Thomas's algorithm, at the flows ls and vs; each
// flow into x.
fn (col &Column) balances_at_k(ks [][]f64, ls []f64, vs []f64, feed [][]f64, u []f64, mut x []f64) {
	n := col.n
	for k in 0 .. col.c {
		mut sub := []f64{len: n}
		mut diag := []f64{len: n}
		mut upper := []f64{len: n}
		mut rhs := []f64{len: n}
		mut sf := []f64{len: n}
		for j in 0 .. n {
			sf[j] = if col.incipient(j) { ks[j][k] } else { ks[j][k] * vs[j] / ls[j] }
		}
		for j in 0 .. n {
			a := 1.0 + if col.liq_free[j] >= 0 {
				u[col.liq_free[j]]
			} else if col.liq_rate[j] > 0.0 {
				col.liq_rate[j] / ls[j]
			} else {
				col.liq_s[j]
			}
			bb := if col.incipient(j) {
				0.0
			} else if col.vap_free[j] >= 0 {
				1.0 + u[col.vap_free[j]]
			} else {
				1.0 + (if col.vap_rate[j] > 0.0 { col.vap_rate[j] / vs[j] } else { col.vap_s[j] })
			}
			diag[j] = a + bb * sf[j]
			sub[j] = if j > 0 { -1.0 } else { 0.0 }
			upper[j] = if j < n - 1 { -sf[j + 1] } else { 0.0 }
			rhs[j] = feed[j][k]
		}
		for j in 1 .. n {
			m := sub[j] / diag[j - 1]
			diag[j] -= m * upper[j - 1]
			rhs[j] -= m * rhs[j - 1]
		}
		mut l := []f64{len: n}
		l[n - 1] = rhs[n - 1] / diag[n - 1]
		for j := n - 2; j >= 0; j-- {
			l[j] = (rhs[j] - upper[j] * l[j + 1]) / diag[j]
		}
		for j in 0 .. n {
			lj := math.max(l[j], 1e-12 * col.fref)
			x[col.l_at(j, k)] = lj
			x[col.v_at(j, k)] = math.max(sf[j] * lj, 1e-12 * col.fref)
		}
	}
}
