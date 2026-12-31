module columns

import math
import numeric
import quantity
import thermo

// The MESH equations in Naphtali and Sandholm's variables (D5), stage j's
// rows in its own block:
//
//     Mᵢⱼ = aⱼlᵢⱼ + bⱼvᵢⱼ − lᵢ,ⱼ₋₁ − vᵢ,ⱼ₊₁ − fᵢⱼ                    (fref)
//     Eᵢⱼ = ln(vᵢⱼ/Vⱼ) + ln φᵢⱼⱽ − ln(lᵢⱼ/Lⱼ) − ln φᵢⱼᴸ
//         = ln yᵢⱼ − ln(ηⱼKᵢⱼxᵢⱼ + (1 − ηⱼ)yᵢ,ⱼ₊₁)  on a tray of efficiency ηⱼ < 1
//     Hⱼ  = aⱼH̃ᴸⱼ + bⱼHⱽⱼ − H̃ᴸⱼ₋₁ − Hⱽⱼ₊₁ − H_Fⱼ − Qⱼ             (href)
//
// aⱼ and bⱼ are the liquid and vapour leaving stage j over what flows on,
// 1 + a draw's ratio (U/L, a rate's over the flow); ηⱼ is a tray's Murphree
// efficiency (M16's D12), its Kᵢⱼ = φᵢⱼᴸ/φᵢⱼⱽ at the compositions the stage has, as
// Naphtali and Sandholm take it, and yᵢ,ⱼ₊₁ the vapour rising into it, its feeds' own
// at the bottom. H̃ᴸ is the liquid as it
// leaves, subcooled from a total condenser. Qⱼ is a stage's heaters', and
// the condenser's or reboiler's duty, a border unknown. A total
// condenser's vapour is incipient, bⱼ = 0, its scale set by Vⱼ = Lⱼ in its
// block, and its energy balance is a border row; a total or mixed
// condenser's liquid distillate is s·L₀, aⱼ = 1 + s, s in the border, and so
// is a free draw's ratio (D10), aⱼ or bⱼ = 1 + r. An extractor's vapour is its second
// liquid (M16's D14), and stages held at a T have Tⱼ/T − 1 in place of Hⱼ. Each
// row's derivatives are exact through the phase seam: ln φ's, Cp, and each
// partial molar enthalpy, h̄ᵢ = hᵢⁱᵍ(T) − RT²(∂ln φᵢ/∂T)_P,n. The specs'
// rows are specs.v's.

// Side is one phase of a stage, as the rows need it.
struct Side {
	st   thermo.State
	d    thermo.LnPhiDerivs
	h    f64   // the phase's total enthalpy, W
	cp   f64   // ∂H/∂T at its P and flows, W/K
	hbar []f64 // each active component's partial molar enthalpy, J/mol
}

// Sides is a stage's two phases, and its liquid as it leaves.
struct Sides {
	liq Side
	vap Side
	out Side // the liquid leaving: liq, or a total condenser's subcooled
	// dout is ∂T_out/∂T: 1, or 0 for a subcooling to a given T.
	dout f64
}

// MeshError is a column state at which the equations can't be evaluated:
// a flow that isn't positive, or a phase the model won't give, at a stage.
pub struct MeshError {
	Error
pub:
	stage  int // 1-based
	reason string
}

// msg says where and why.
pub fn (e MeshError) msg() string {
	return 'stage ${e.stage}: ${e.reason}'
}

fn (col &Column) h_ig(t f64) []f64 {
	mut h := []f64{len: col.c}
	for k, i in col.active {
		ig := col.fluid.ideal[i]
		dhf := ig.dhf or { 0.0 }
		h[k] = dhf + ig.cp.int_cp(thermo.t_ref, t)
	}
	return h
}

fn (col &Column) side(j int, t f64, flows []f64, root thermo.Root, hig []f64) !Side {
	m := col.fluid.model
	st := m.phase(t, col.p[j], col.full(flows), root) or {
		return MeshError{
			stage:  j + 1
			reason: 'no ${root} phase at ${quantity.said(t, .temperature)}: ${err.msg()}'
		}
	}
	d := m.ln_phi_derivs(st) or {
		return MeshError{
			stage:  j + 1
			reason: 'no derivatives of ln φ at ${quantity.said(t, .temperature)}: ${err.msg()}'
		}
	}
	pr := col.fluid.props(st)
	mut hbar := []f64{len: col.c}
	for k, i in col.active {
		hbar[k] = hig[k] - thermo.r_gas * t * t * d.dt[i]
	}
	return Side{
		st:   st
		d:    d
		h:    pr.h
		cp:   pr.cp
		hbar: hbar
	}
}

// sides evaluates every stage's phases at (x, u), refusing a flow that
// isn't positive and finite or a T that isn't.
fn (col &Column) sides(x []f64, u []f64) ![]Sides {
	if x.len != col.nvar || u.len != col.nb {
		return error('a column state has ${col.nvar} variables and ${col.nb} in the border, not ${x.len} and ${u.len}')
	}
	mut out := []Sides{cap: col.n}
	for j in 0 .. col.n {
		t := x[col.t_at(j)]
		if !(t > 0.0) || !math.is_finite(t) {
			return MeshError{
				stage:  j + 1
				reason: 'T is ${quantity.said(t, .temperature)}'
			}
		}
		for q in 0 .. 2 * col.c {
			v := x[col.offsets[j] + q]
			if !(v > 0.0) || !math.is_finite(v) {
				rising, falling := col.phases()
				what := if q < col.c { rising } else { falling }
				return MeshError{
					stage:  j + 1
					reason: '${what} flow of component ${col.active[q % col.c]} is ${quantity.said(v, .molar_flow)}'
				}
			}
		}
		for r in [col.liq_free[j], col.vap_free[j]] {
			if r >= 0 && (!(u[r] > 0.0) || !math.is_finite(u[r])) {
				what := if j == 0 && r == col.sb {
					"the liquid distillate's ratio to the reflux"
				} else {
					"a draw's ratio to the phase flowing on"
				}
				return MeshError{
					stage:  j + 1
					reason: '${what} is ${u[r]}'
				}
			}
		}
		hig := col.h_ig(t)
		l := x[col.l_at(j, 0)..col.l_at(j, 0) + col.c]
		v := x[col.v_at(j, 0)..col.v_at(j, 0) + col.c]
		liq := col.side(j, t, l, .liquid, hig)!
		vap := col.side(j, t, v, col.config.up, hig)!
		mut o := liq
		mut dout := 1.0
		if j == 0 && col.config.condenser == .total
			&& (col.config.subcool_t != 0.0 || col.config.subcool_margin != 0.0) {
			tout := if col.config.subcool_t != 0.0 {
				col.config.subcool_t
			} else {
				t - col.config.subcool_margin
			}
			dout = if col.config.subcool_t != 0.0 { 0.0 } else { 1.0 }
			o = col.side(j, tout, l, .liquid, col.h_ig(tout))!
		}
		out << Sides{
			liq:  liq
			vap:  vap
			out:  o
			dout: dout
		}
	}
	return out
}

// phases is what a message calls what rises through the column and what falls.
fn (col &Column) phases() (string, string) {
	return if col.config.up == .vapor { 'vapour', 'liquid' } else { 'extract', 'raffinate' }
}

// ColumnJacobian is the bordered system's Jacobian (D6 as amended in
// step 4): a, the stages' rows in their variables, block tridiagonal; b,
// those rows in the border's unknowns, a column of nvar entries for each;
// c and d, the border's rows in each, a row for each.
pub struct ColumnJacobian {
pub mut:
	a numeric.BlockTridiagonal
	b [][]f64
	c [][]f64
	d [][]f64
}

// new_jacobian is a Jacobian's storage for the column.
pub fn (col &Column) new_jacobian() ColumnJacobian {
	return ColumnJacobian{
		a: numeric.new_block_tridiagonal(col.sizes) or { panic("a column's sizes are positive") }
		b: [][]f64{len: col.nb, init: []f64{len: col.nvar}}
		c: [][]f64{len: col.nb, init: []f64{len: col.nvar}}
		d: [][]f64{len: col.nb, init: []f64{len: col.nb}}
	}
}

// rows is the bordered system's rows at (x, u): the stages', scaled as
// above, and the border's, a total condenser's energy balance first, then
// each spec.
pub fn (col &Column) rows(x []f64, u []f64) !([]f64, []f64) {
	mut none_ := ColumnJacobian{}
	return col.all_rows(x, u, false, mut none_)
}

// jacobian is the rows at (x, u), with their exact Jacobian written into j.
pub fn (col &Column) jacobian(x []f64, u []f64, mut j ColumnJacobian) !([]f64, []f64) {
	if j.a.sizes != col.sizes || j.b.len != col.nb || j.c.len != col.nb {
		return error('the Jacobian has blocks ${j.a.sizes} and a border of ${j.b.len}, the column ${col.sizes} and ${col.nb}')
	}
	return col.all_rows(x, u, true, mut j)
}

fn (col &Column) all_rows(x []f64, u []f64, want bool, mut j ColumnJacobian) !([]f64, []f64) {
	f, e0, e0deps := col.eval(x, u, want, mut j.a, mut j.b)!
	mut g := []f64{}
	mut first := 0
	if col.config.condenser == .total {
		g << e0
		if want {
			for q in 0 .. col.nvar {
				j.c[0][q] = 0.0
			}
			for q in 0 .. col.nb {
				j.d[0][q] = 0.0
			}
			for e in e0deps {
				if e.i < col.nvar {
					j.c[0][e.i] += e.d
				} else {
					j.d[0][e.i - col.nvar] += e.d
				}
			}
		}
		first = 1
	}
	g << col.spec_rows(x, u, want, mut j.c, mut j.d, first)
	return f, g
}

// put adds v to the entry in row r of block row j, column q of block column
// jj (j − 1, j or j + 1).
fn put(mut jac numeric.BlockTridiagonal, j int, r int, jj int, q int, v f64) {
	if jj == j {
		jac.diag[j][r * jac.sizes[j] + q] += v
	} else if jj == j - 1 {
		jac.lower[j][r * jac.sizes[j - 1] + q] += v
	} else {
		jac.upper[j][r * jac.sizes[j + 1] + q] += v
	}
}

// Leaving is how much of a stage's liquid and vapour leaves it, over what
// flows on: a = 1 + U/L, b = 1 + W/V, and their derivatives in each of the
// stage's liquid (vapour) flows, the same for every component.
struct Leaving {
	a    f64
	da   f64 // ∂a/∂lₘ
	b    f64
	db   f64  // ∂b/∂vₘ
	l    f64  // L
	v    f64  // V
	vout bool // whether the vapour leaves at all
}

fn (col &Column) leaving(x []f64, u []f64, j int) Leaving {
	mut l := 0.0
	mut v := 0.0
	for k in 0 .. col.c {
		l += x[col.l_at(j, k)]
		v += x[col.v_at(j, k)]
	}
	mut a := 1.0
	mut da := 0.0
	if col.liq_free[j] >= 0 {
		a = 1.0 + u[col.liq_free[j]]
	} else if col.liq_rate[j] > 0.0 {
		a = 1.0 + col.liq_rate[j] / l
		da = -col.liq_rate[j] / (l * l)
	} else {
		a = 1.0 + col.liq_s[j]
	}
	mut b := 1.0
	mut db := 0.0
	if col.incipient(j) {
		b = 0.0
	} else if col.vap_free[j] >= 0 {
		b = 1.0 + u[col.vap_free[j]]
	} else if col.vap_rate[j] > 0.0 {
		b = 1.0 + col.vap_rate[j] / v
		db = -col.vap_rate[j] / (v * v)
	} else {
		b = 1.0 + col.vap_s[j]
	}
	return Leaving{
		a:    a
		da:   da
		b:    b
		db:   db
		l:    l
		v:    v
		vout: !col.incipient(j)
	}
}

// place adds the terms of a row's derivative, each in z = (x, u), to row
// r of block row j: x's into the blocks, u's into the border's columns.
fn (col &Column) place(mut jac numeric.BlockTridiagonal, mut b [][]f64, j int, r int, deps []Dep) {
	size := 2 * col.c + 1
	for e in deps {
		if e.i < col.nvar {
			put(mut jac, j, r, e.i / size, e.i % size, e.d)
		} else {
			b[e.i - col.nvar][col.offsets[j] + r] += e.d
		}
	}
}

// duty is the condenser's or reboiler's duty on stage j, a border
// unknown, or 0; and which border column it is.
fn (col &Column) duty(u []f64, j int) (f64, int) {
	if j == 0 && col.qc >= 0 {
		return u[col.qc], col.qc
	}
	if j == col.n - 1 && col.qr >= 0 {
		return u[col.qr], col.qr
	}
	return 0.0, -1
}

// Tray is a tray of efficiency below 1 as its E rows need it, each active component's:
// the vapour that would be in equilibrium with its liquid, Kx, the vapour rising into it,
// and what it lets go, s = ηKx + (1 − η)y, which its own vapour must be.
struct Tray {
	kx   []f64
	from []f64
	s    []f64
}

// tray is stage j's, with the liquid's and the vapour's states there.
fn (col &Column) tray(x []f64, j int, liq thermo.State, vap thermo.State) Tray {
	c := col.c
	eta := col.eff[j]
	mut l := 0.0
	for k in 0 .. c {
		l += x[col.l_at(j, k)]
	}
	mut from := []f64{len: c}
	if j == col.n - 1 {
		from = col.rises.clone()
	} else {
		mut v := 0.0
		for k in 0 .. c {
			v += x[col.v_at(j + 1, k)]
		}
		for k in 0 .. c {
			from[k] = x[col.v_at(j + 1, k)] / v
		}
	}
	mut kx := []f64{len: c}
	mut s := []f64{len: c}
	for k, i in col.active {
		kx[k] = x[col.l_at(j, k)] / l * math.exp(liq.ln_phi[i] - vap.ln_phi[i])
		s[k] = eta * kx[k] + (1.0 - eta) * from[k]
	}
	return Tray{
		kx:   kx
		from: from
		s:    s
	}
}

// tray_rows is stage j's E rows where it's a tray of efficiency below 1.
fn (col &Column) tray_rows(x []f64, sd &Sides, lv Leaving, j int, want bool, mut f []f64, mut jac numeric.BlockTridiagonal) {
	c := col.c
	o := col.offsets[j]
	eta := col.eff[j]
	vap, liq := sd.vap, sd.liq
	tr := col.tray(x, j, liq.st, vap.st)
	mut below := 0.0
	if j < col.n - 1 {
		for k in 0 .. c {
			below += x[col.v_at(j + 1, k)]
		}
	}
	for k in 0 .. c {
		i := col.active[k]
		vk := x[col.v_at(j, k)]
		lk := x[col.l_at(j, k)]
		f[o + c + k] = math.log(vk / lv.v) - math.log(tr.s[k])
		if !want {
			continue
		}
		// The shares of s that Kx and the rising vapour are.
		w := eta * tr.kx[k] / tr.s[k]
		up := (1.0 - eta) * tr.from[k] / tr.s[k]
		for q in 0 .. c {
			iq := col.active[q]
			dik := if q == k { 1.0 } else { 0.0 }
			put(mut jac, j, c + k, j, q, dik / vk - 1.0 / lv.v +
				w * vap.d.dn[i * col.nc + iq] / lv.v)
			put(mut jac, j, c + k, j, c + q, -w * ((dik / lk - 1.0 / lv.l) +
				liq.d.dn[i * col.nc + iq] / lv.l))
			if j < col.n - 1 {
				put(mut jac, j, c + k, j + 1, q, -up * (dik / x[col.v_at(j + 1, k)] - 1.0 / below))
			}
		}
		put(mut jac, j, c + k, j, 2 * c, w * (vap.d.dt[i] - liq.d.dt[i]))
	}
}

// eval is the stages' rows at (x, u), with their Jacobian if asked, and a
// total condenser's energy balance with its derivative's terms (0 and none
// otherwise), the border's row.
fn (col &Column) eval(x []f64, u []f64, want bool, mut jac numeric.BlockTridiagonal, mut b [][]f64) !([]f64, f64, []Dep) {
	sd := col.sides(x, u)!
	c := col.c
	n := col.n
	if want {
		jac.zero()
		for k in 0 .. b.len {
			for q in 0 .. b[k].len {
				b[k][q] = 0.0
			}
		}
	}
	mut f := []f64{len: col.nvar}
	for j in 0 .. n {
		o := col.offsets[j]
		lv := col.leaving(x, u, j)
		// M rows.
		for k in 0 .. c {
			lk := x[col.l_at(j, k)]
			vk := x[col.v_at(j, k)]
			mut m := lv.a * lk + lv.b * vk - col.feed[j][k]
			if j > 0 {
				m -= x[col.l_at(j - 1, k)]
			}
			if j < n - 1 {
				m -= x[col.v_at(j + 1, k)]
			}
			f[o + k] = m / col.fref
			if want {
				for q in 0 .. c {
					dl := (if q == k { lv.a } else { 0.0 }) + lk * lv.da
					dv := (if q == k { lv.b } else { 0.0 }) + vk * lv.db
					put(mut jac, j, k, j, c + q, dl / col.fref)
					put(mut jac, j, k, j, q, dv / col.fref)
				}
				if col.liq_free[j] >= 0 {
					b[col.liq_free[j]][o + k] += lk / col.fref
				}
				if col.vap_free[j] >= 0 {
					b[col.vap_free[j]][o + k] += vk / col.fref
				}
				if j > 0 {
					put(mut jac, j, k, j - 1, c + k, -1.0 / col.fref)
				}
				if j < n - 1 {
					put(mut jac, j, k, j + 1, k, -1.0 / col.fref)
				}
			}
		}
		// E rows.
		vap := sd[j].vap
		liq := sd[j].liq
		if col.eff[j] < 1.0 {
			col.tray_rows(x, &sd[j], lv, j, want, mut f, mut jac)
		}
		for k in 0 .. if col.eff[j] < 1.0 { 0 } else { c } {
			i := col.active[k]
			vk := x[col.v_at(j, k)]
			lk := x[col.l_at(j, k)]
			f[o + c + k] = math.log(vk / lv.v) + vap.st.ln_phi[i] - math.log(lk / lv.l) - liq.st.ln_phi[i]
			if want {
				for q in 0 .. c {
					iq := col.active[q]
					dik := if q == k { 1.0 } else { 0.0 }
					put(mut jac, j, c + k, j, q, dik / vk - 1.0 / lv.v +
						vap.d.dn[i * col.nc + iq] / lv.v)
					put(mut jac, j, c + k, j, c + q, -(dik / lk - 1.0 / lv.l) - liq.d.dn[i * col.nc + iq] / lv.l)
				}
				put(mut jac, j, c + k, j, 2 * c, vap.d.dt[i] - liq.d.dt[i])
			}
		}
		// The energy balance; a total condenser's incipient vapour's scale,
		// V₀ = L₀, its energy balance being the border's.
		r := 2 * c
		if col.incipient(j) {
			f[o + r] = (lv.v - lv.l) / col.fref
			if want {
				for q in 0 .. c {
					put(mut jac, j, r, j, q, 1.0 / col.fref)
					put(mut jac, j, r, j, c + q, -1.0 / col.fref)
				}
			}
		} else if col.config.held > 0.0 {
			f[o + r] = x[col.t_at(j)] / col.config.held - 1.0
			if want {
				put(mut jac, j, r, j, r, 1.0 / col.config.held)
			}
		} else {
			h, deps := col.energy_terms(x, u, sd, j, want)
			f[o + r] = h
			if want {
				col.place(mut jac, mut b, j, r, deps)
			}
		}
	}
	if col.config.condenser == .total {
		e0, deps := col.energy_terms(x, u, sd, 0, want)
		return f, e0, deps
	}
	return f, 0.0, []Dep{}
}

// energy_terms is stage j's energy balance over href, its Q its heaters'
// and the condenser's or reboiler's duty from the border, and, if asked,
// its derivative's terms in z = (x, u).
fn (col &Column) energy_terms(x []f64, u []f64, sd []Sides, j int, want bool) (f64, []Dep) {
	c := col.c
	n := col.n
	lv := col.leaving(x, u, j)
	s := sd[j]
	q, qcol := col.duty(u, j)
	mut h := lv.a * s.out.h - col.feed_h[j] - col.heat[j] - q
	if lv.vout {
		h += lv.b * s.vap.h
	}
	if j > 0 {
		h -= sd[j - 1].out.h
	}
	if j < n - 1 {
		h -= sd[j + 1].vap.h
	}
	if !want {
		return h / col.href, []Dep{}
	}
	href := col.href
	mut deps := []Dep{cap: 6 * c + 6}
	for m in 0 .. c {
		deps << Dep{col.l_at(j, m), (lv.a * s.out.hbar[m] + s.out.h * lv.da) / href}
		if lv.vout {
			deps << Dep{col.v_at(j, m), (lv.b * s.vap.hbar[m] + s.vap.h * lv.db) / href}
		}
		if j > 0 {
			deps << Dep{col.l_at(j - 1, m), -sd[j - 1].out.hbar[m] / href}
		}
		if j < n - 1 {
			deps << Dep{col.v_at(j + 1, m), -sd[j + 1].vap.hbar[m] / href}
		}
	}
	mut dt := lv.a * s.out.cp * s.dout
	if lv.vout {
		dt += lv.b * s.vap.cp
	}
	deps << Dep{col.t_at(j), dt / href}
	if col.liq_free[j] >= 0 {
		deps << Dep{col.nvar + col.liq_free[j], s.out.h / href}
	}
	if col.vap_free[j] >= 0 {
		deps << Dep{col.nvar + col.vap_free[j], s.vap.h / href}
	}
	if j > 0 {
		deps << Dep{col.t_at(j - 1), -sd[j - 1].out.cp * sd[j - 1].dout / href}
	}
	if j < n - 1 {
		deps << Dep{col.t_at(j + 1), -sd[j + 1].vap.cp / href}
	}
	if qcol >= 0 {
		deps << Dep{col.nvar + qcol, -1.0 / href}
	}
	return h / href, deps
}
