module columns

import flash
import flowsheet
import math
import numeric
import thermo

// A shortcut column's derivatives (M13 step 2). Its design is a chain of
// closed forms but for two places. The distillate's non-keys and the α's
// depend on each other, which is a linear system for how the distillate
// moves; and Underwood's roots are implicit, each one's slope from its own
// equation. The stages, N, N_R and the feed's, leave the column by no stream,
// so nothing asks for theirs.

// Saturated is a mixture's bubble or dew point, and how it moves with each of
// its flows and with P: nc + 1 columns.
struct Saturated {
	nc  int
	h   f64   // its enthalpy, W
	d_h []f64 // and its slopes
	k   []f64 // ln Kᵢ's, nc rows of nc + 1
}

fn saturated(fl thermo.Fluid, p f64, beta f64, n []f64) !Saturated {
	nc := n.len
	m := nc + 1
	r := flash.pvf(fl.model, p, beta, normalised(n))!
	mut dn := []f64{len: nc * m}
	for i in 0 .. nc {
		dn[i * m + i] = 1.0
	}
	mut dp := []f64{len: m}
	dp[nc] = 1.0
	g := r.tangents(fl, sum(n), [flash.Held.p, .beta]!, flash.Moves{dn, dp, []f64{len: m}})!
	mut k := []f64{len: nc * m}
	mut h := 0.0
	for w, ph in r.phases {
		h += sum(n) * ph.fraction * fl.props(ph.state).h
		sign := if ph.label == .vapor { -1.0 } else { 1.0 }
		d := fl.model.ln_phi_derivs(ph.state)!
		for i in 0 .. nc {
			for j in 0 .. m {
				mut x := d.dt[i] * g.t[j] + d.dp[i] * g.p[j]
				for q in 0 .. nc {
					x += d.dn[i * nc + q] * g.phases[w].x[q * m + j]
				}
				k[i * m + j] += sign * x
			}
		}
	}
	return Saturated{nc, h, g.h(), k}
}

// moves is a row over the flows and P, times how those move, dn in rows of m.
fn (s Saturated) moves(row []f64, dn []f64, dp []f64) []f64 {
	m := dp.len
	mut out := []f64{len: m}
	for j in 0 .. m {
		out[j] = row[s.nc] * dp[j]
		for i in 0 .. s.nc {
			out[j] += row[i] * dn[i * m + j]
		}
	}
	return out
}

// half is half of ln Kᵢ's slope by q less the heavy key's: an end's share of
// ln αᵢ's, the geometric mean of the two ends'.
fn (s Saturated) half(hk int, i int, q int) f64 {
	w := s.nc + 1
	return 0.5 * (s.k[i * w + q] - s.k[hk * w + q])
}

// exact_inputs are its recoveries, its reflux and its pressure.
pub fn (u ShortcutUnit) exact_inputs() []string {
	return ['recoveries', 'reflux_factor', 'reflux_ratio', 'pressure']
}

// tangents is the design's, at the answer it has.
pub fn (u ShortcutUnit) tangents(at flowsheet.Moving) !flowsheet.UnitTangents {
	fl, spec, m := at.fl, u.spec, at.m
	feed, g := at.inlets[0], at.tangents[0]
	f, nc, p := feed.flows, feed.flows.len, spec.pressure
	lk, hk := spec.light_key, spec.heavy_key
	for i in 0 .. nc {
		if f[i] == 0.0 && g.n[i * m..(i + 1) * m].any(it != 0.0) {
			return flowsheet.NotExact{
				reason: 'component ${i} is not in its feed, and Underwood has no root for it yet'
			}
		}
	}
	design := at.outcome.shortcut or { return u.no_derivative('it was calculated with no design') }
	d, b := at.outcome.outlets[0].flows, at.outcome.outlets[1].flows
	alpha, n_min := design.alpha, design.n_min
	dp := at.input('pressure')
	total := spec.condenser == .total
	bubble := saturated(fl, p, 0.0, d) or { return u.no_derivative(err.msg()) }
	dew := saturated(fl, p, 1.0, d) or { return u.no_derivative(err.msg()) }
	bottom := saturated(fl, p, 0.0, b) or { return u.no_derivative(err.msg()) }
	top := if total { bubble } else { dew }

	// The keys' distillate flows, and ln S and ln(d/b) of the heavy key.
	rl, rh := spec.lk_recovery, spec.hk_recovery
	drl, drh := at.input('recoveries[0]'), at.input('recoveries[1]')
	// Each ln α's slopes by the distillate's flows and P, and by the bottoms'.
	ln_lk := math.log(alpha[lk])
	mut a := []f64{len: nc * nc}
	mut rhs := [][]f64{len: m, init: []f64{len: nc}}
	for i in 0 .. nc {
		a[i * nc + i] = 1.0
		if i == lk || i == hk {
			for j in 0 .. m {
				df := g.n[i * m + j]
				rhs[j][i] = if i == lk { rl * df + drl[j] * f[i] } else { rh * df + drh[j] * f[i] }
			}
			continue
		}
		if f[i] == 0.0 {
			continue
		}
		// dᵢ = fᵢr/(1 + r), ln r = ln(d/b of the heavy key) + N·ln αᵢ, and
		// N = ln S/ln α of the light key.
		ln_i := math.log(alpha[i])
		share := d[i] * b[i] / f[i]
		lean := ln_i / ln_lk
		for c in 0 .. nc {
			own := top.half(hk, i, c) - bottom.half(hk, i, c)
			light := top.half(hk, lk, c) - bottom.half(hk, lk, c)
			a[i * nc + c] -= share * n_min * (own - lean * light)
		}
		for j in 0 .. m {
			mut own := (top.half(hk, i, nc) + bottom.half(hk, i, nc)) * dp[j]
			mut light := (top.half(hk, lk, nc) + bottom.half(hk, lk, nc)) * dp[j]
			for c in 0 .. nc {
				own += bottom.half(hk, i, c) * g.n[c * m + j]
				light += bottom.half(hk, lk, c) * g.n[c * m + j]
			}
			d_ratio := drh[j] / (rh * (1.0 - rh))
			d_ln_s := drl[j] / (rl * (1.0 - rl)) - d_ratio
			rhs[j][i] = share * (d_ratio + lean * d_ln_s + n_min * (own - lean * light)) + d[i] / f[i] * g.n[i * m + j]
		}
	}
	lu := numeric.lu_factor(a, nc) or { return u.no_derivative(err.msg()) }
	mut dd := []f64{len: nc * m}
	mut db := []f64{len: nc * m}
	for j in 0 .. m {
		x := lu.solve(rhs[j]) or { return u.no_derivative(err.msg()) }
		for i in 0 .. nc {
			dd[i * m + j] = x[i]
			db[i * m + j] = g.n[i * m + j] - x[i]
		}
	}
	mut d_alpha := []f64{len: nc * m}
	for i in 0 .. nc {
		if f[i] == 0.0 {
			continue
		}
		for j in 0 .. m {
			mut x := (top.half(hk, i, nc) + bottom.half(hk, i, nc)) * dp[j]
			for c in 0 .. nc {
				x += top.half(hk, i, c) * dd[c * m + j] + bottom.half(hk, i, c) * db[c * m + j]
			}
			d_alpha[i * m + j] = alpha[i] * x
		}
	}

	d_r := u.reflux_tangent(at, design, d, dp, dd, d_alpha) or { return u.no_derivative(err.msg()) }

	// The products, saturated, and the duties: the condenser takes the
	// distillate's latent heat R + 1 times, or R, and the reboiler closes the
	// balance.
	h_liq, h_vap := bubble.moves(bubble.d_h, dd, dp), dew.moves(dew.d_h, dd, dp)
	h_bottoms := bottom.moves(bottom.d_h, db, dp)
	times := if total { design.r + 1.0 } else { design.r }
	mut qc := []f64{len: m}
	mut qr := []f64{len: m}
	h_top := if total { h_liq } else { h_vap }
	for j in 0 .. m {
		qc[j] = d_r[j] * (bubble.h - dew.h) + times * (h_liq[j] - h_vap[j])
		qr[j] = h_top[j] + h_bottoms[j] - g.h[j] - qc[j]
	}
	return flowsheet.UnitTangents{
		outlets: [flowsheet.Tangent{dd, dp.clone(), h_top.clone()},
			flowsheet.Tangent{db, dp.clone(), h_bottoms}]
		energy:  [qc, qr]
	}
}

fn (u ShortcutUnit) no_derivative(reason string) IError {
	return flowsheet.FlowsheetError{
		kind:   .column_failed
		unit:   u.name
		reason: 'its derivatives: ${reason}'
	}
}

// reflux_tangent is how R moves: its own where it's given, or R_min's by its
// factor, from Underwood's two equations.
fn (u ShortcutUnit) reflux_tangent(at flowsheet.Moving, design flowsheet.ShortcutResult, d []f64, dp []f64, dd []f64, d_alpha []f64) ![]f64 {
	spec, m := u.spec, at.m
	if spec.reflux_factor == 0.0 {
		return at.input('reflux_ratio').clone()
	}
	f, g := at.inlets[0].flows, at.tangents[0]
	nc := f.len
	lk, hk := spec.light_key, spec.heavy_key
	alpha, q := design.alpha, design.q
	// q = (H_dew − H_F)/(H_dew − H_bub), the feed's at the column's pressure.
	bub, dew := saturated(at.fl, spec.pressure, 0.0, f)!, saturated(at.fl, spec.pressure, 1.0, f)!
	d_bub, d_dew := bub.moves(bub.d_h, g.n, dp), dew.moves(dew.d_h, g.n, dp)
	uw := underwood(alpha, f, q, lk, hk, d[lk], d[hk])!
	ftot := sum(f)
	d_ftot := g.flow()
	lightest := alpha[uw.distributing[0]]
	unknown := uw.distributing.filter(it != lk && it != hk)
	size := uw.roots.len
	mut a := []f64{len: size * size}
	mut rhs := [][]f64{len: m, init: []f64{len: size}}
	for r, theta in uw.roots {
		a[r * size] = -1.0
		for c, i in unknown {
			a[r * size + 1 + c] = alpha[i] / (alpha[i] - theta)
		}
		mut slope := 0.0
		for i in 0 .. nc {
			if f[i] > 0.0 {
				away := alpha[i] - theta
				slope += alpha[i] * f[i] / ftot / (away * away)
			}
		}
		for j in 0 .. m {
			// θ's own equation, Σ αz/(α − θ) = 1 − q.
			d_q := (d_dew[j] - g.h[j] - q * (d_dew[j] - d_bub[j])) / (dew.h - bub.h)
			mut moved := d_q
			for i in 0 .. nc {
				if f[i] > 0.0 {
					away := alpha[i] - theta
					dz := (g.n[i * m + j] - f[i] / ftot * d_ftot[j]) / ftot
					moved += dz * alpha[i] / away - f[i] / ftot * theta * d_alpha[i * m + j] / (away * away)
				}
			}
			d_theta := -moved / slope
			// Σ αd/(α − θ) = V_min, what of it moves but the unknown flows.
			mut s := 0.0
			for i in 0 .. nc {
				if f[i] == 0.0 {
					continue
				}
				away := alpha[i] - theta
				s += uw.d[i] * (alpha[i] * d_theta - theta * d_alpha[i * m + j]) / (away * away)
				if i !in unknown {
					s += alpha[i] / away * least_distillate(alpha, lightest, lk, hk, g.n, dd, i, j, m)
				}
			}
			rhs[j][r] = -s
		}
	}
	lu := numeric.lu_factor(a, size)!
	d_factor := at.input('reflux_factor')
	mut out := []f64{len: m}
	for j in 0 .. m {
		x := lu.solve(rhs[j])!
		mut d_total := numeric.sum(x[1..])
		for i in 0 .. nc {
			if f[i] > 0.0 && i !in unknown {
				d_total += least_distillate(alpha, lightest, lk, hk, g.n, dd, i, j, m)
			}
		}
		d_min := (x[0] - (uw.r_min + 1.0) * d_total) / uw.d_total
		out[j] = spec.reflux_factor * d_min + d_factor[j] * uw.r_min
	}
	return out
}

// least_distillate is how the distillate at minimum reflux moves in a
// component whose flow there is known: a key's as its recovery gives it, one
// lighter than those that distribute all of its feed, one heavier nothing.
fn least_distillate(alpha []f64, lightest f64, lk int, hk int, dn []f64, dd []f64, i int, j int, m int) f64 {
	if i == lk || i == hk {
		return dd[i * m + j]
	}
	return if alpha[i] > lightest { dn[i * m + j] } else { 0.0 }
}
