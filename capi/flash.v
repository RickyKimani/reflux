module capi

// Stability and flashes at many points (M10a step 4), in one layout for every
// flash (D6): the whole's β, T, P, H, S and V; each phase's fraction, V, H, S
// and composition, in the place of its label, liquid, vapour or, since ABI 2
// (M10b's D9), liquid2; and the number of phases. Each point is the V API's
// answer, with H, S and V summed over the phases in the order the flash gives
// them, as flowsheet.Stream does.
import flash
import math
import numeric
import quantity
import thermo

// Flashes, as reflux.h numbers them: what a point's two values are.
const flash_pt = i32(0) // T, P
const flash_ph = i32(1) // P, H
const flash_ps = i32(2) // P, S
const flash_tv = i32(3) // T, V
const flash_uv = i32(4) // U, V
const flash_tvf = i32(5) // T, β
const flash_pvf = i32(6) // P, β

// flash_specs names them as reflux.h does: REFLUX_FLASH_PT and so on.
const flash_specs = {
	'PT':  flash_pt
	'PH':  flash_ph
	'PS':  flash_ps
	'TV':  flash_tv
	'UV':  flash_uv
	'TVF': flash_tvf
	'PVF': flash_pvf
}

// A flash's values and a phase's, in reflux.h's order.
const flash_names = ['beta', 't', 'p', 'h', 's', 'v']
const phase_names = ['fraction', 'v', 'h', 's']
const n_flash = flash_names.len
const n_phase = phase_names.len

// A flash's places for its phases, by label (reflux.h's REFLUX_PHASES):
// liquid, vapour and liquid2.
const n_places = 3

// place is a phase's place in the layout, its label's number in reflux.h.
fn place(l thermo.PhaseLabel) int {
	return match l {
		.liquid { int(liquid) }
		.vapor { int(vapor) }
		.liquid2 { int(liquid2) }
	}
}

// flash_status is the point status of a flash's failure: its kind's, in
// flash.Failure's order, which reflux.h's numbers follow from 1.
fn flash_status(e IError) i32 {
	if e is flash.FlashError {
		return match e.kind {
			.bad_input { point_bad_input }
			.no_convergence { point_no_convergence }
			.no_volume_root { point_no_volume_root }
			.more_phases { point_more_phases }
			.phases_swapped { point_phases_swapped }
			.outside_envelope { point_outside_envelope }
		}
	}
	return status_of(e)
}

// StabilityPoint is one point of reflux_stability.
struct StabilityPoint {
	stable bool
	tm     f64
	w      []f64
}

// stability_point tests one feed with the V API's defaults: every trial, so
// that tm is the lowest any reached.
fn stability_point(m thermo.PhaseModel, t f64, p f64, z []f64) !StabilityPoint {
	check_tp(t, p)!
	check_z(z)!
	st := flash.stability(m, t, p, z)!
	mut best := -1
	for i, tr in st.trials {
		if !tr.trivial && (best < 0 || tr.tm < st.trials[best].tm) {
			best = i
		}
	}
	if best < 0 {
		total := numeric.sum(z)
		return StabilityPoint{st.stable, 0.0, z.map(it / total)}
	}
	tr := st.trials[best]
	return StabilityPoint{st.stable, tr.tm, tr.w}
}

// reflux_stability tests many feeds' stability.
@[export: 'reflux_stability']
pub fn reflux_stability(fluid i64, n i64, t &f64, t_len i64, p &f64, p_len i64, z &f64, z_rows i64, stable &i32, tm &f64, w &f64, status &i32, buf &char, buf_len i32) i32 {
	r := enter()
	defer {
		leave(r)
	}
	s := setup_of(fluid) or { return failed(err, buf, buf_len) }
	pts := check_points(n, [voidptr(t), p, z, stable, tm, w, status], ['t', 'p', 'z', 'stable',
		'tm', 'w', 'status']) or { return failed(err, buf, buf_len) }
	pts.check(t_len, 't') or { return failed(err, buf, buf_len) }
	pts.check(p_len, 'p') or { return failed(err, buf, buf_len) }
	pts.check(z_rows, 'z') or { return failed(err, buf, buf_len) }
	nc := s.records.len
	mut reasons := Reasons{}
	for i in 0 .. int(n) {
		zr := row(z_rows, i) * nc
		zi := []f64{len: nc, init: unsafe { z[zr + index] }}
		res := stability_point(s.fluid.model, unsafe { t[row(t_len, i)] }, unsafe { p[row(p_len, i)] },
			zi) or {
			reasons.add(err)
			unsafe {
				stable[i] = -1
				tm[i] = math.nan()
				for j in 0 .. nc {
					w[i * nc + j] = math.nan()
				}
				status[i] = flash_status(err)
			}
			continue
		}
		unsafe {
			stable[i] = if res.stable { 1 } else { 0 }
			tm[i] = res.tm
			for j in 0 .. nc {
				w[i * nc + j] = res.w[j]
			}
			status[i] = point_ok
		}
	}
	write_message(buf, buf_len, reasons.first)
	return ok
}

// FlashPoint is one point of reflux_flash, as it writes it.
struct FlashPoint {
	values   []f64   // n_flash, in reflux.h's order
	phase    [][]f64 // by label: n_phase values each, NaN for an absent phase
	x        [][]f64 // by label: the composition, NaN for an absent phase
	n_phases int
}

// flash_at runs one point's flash, once its two values and z are checked.
fn flash_at(spec i32, f thermo.Fluid, a f64, b f64, z []f64) !flash.FlashResult {
	match spec {
		flash_pt {
			check_tp(a, b)!
		}
		flash_ph {
			check_p(a)!
			check_finite(b, 'H', 'J/mol')!
		}
		flash_ps {
			check_p(a)!
			check_finite(b, 'S', 'J/(mol K)')!
		}
		flash_tv {
			check_t(a)!
			check_volume(b)!
		}
		flash_uv {
			check_finite(a, 'U', 'J/mol')!
			check_volume(b)!
		}
		flash_tvf {
			check_t(a)!
			check_beta(b)!
		}
		flash_pvf {
			check_p(a)!
			check_beta(b)!
		}
		else {
			return error('no flash ${spec}')
		}
	}
	check_z(z)!
	r := match spec {
		flash_pt { flash.pt(f.model, a, b, z)! }
		flash_ph { flash.ph(f, a, b, z)! }
		flash_ps { flash.ps(f, a, b, z)! }
		flash_tv { flash.tv(f.helmholtz()!, a, b, z)! }
		flash_uv { flash.uv(f, a, b, z)! }
		flash_tvf { flash.tvf(f.model, a, b, z)! }
		else { flash.pvf(f.model, a, b, z)! }
	}
	return r
}

fn check_finite(x f64, what string, unit string) ! {
	if !math.is_finite(x) {
		return point_error(point_bad_input, '${what} = ${x} ${unit}: it must be finite')
	}
}

fn check_volume(v f64) ! {
	if !math.is_finite(v) || v <= 0.0 {
		return point_error(point_bad_input, 'V = ${quantity.figures(v, 6)} m3/mol: a molar volume must be finite and above 0')
	}
}

fn check_beta(beta f64) ! {
	if !(beta >= 0.0 && beta <= 1.0) {
		return point_error(point_bad_input, 'β = ${beta}: a vapour fraction must be between 0 and 1')
	}
}

// flash_point is one point of reflux_flash: the flash, then each phase's
// properties and the whole's.
fn flash_point(spec i32, f thermo.Fluid, a f64, b f64, z []f64) !FlashPoint {
	res := flash_at(spec, f, a, b, z)!
	nc := z.len
	mut phase := [][]f64{len: n_places, init: []f64{len: n_phase, init: math.nan()}}
	mut x := [][]f64{len: n_places, init: []f64{len: nc, init: math.nan()}}
	mut h, mut s, mut v := 0.0, 0.0, 0.0
	for ph in res.phases {
		pr := f.props(ph.state)
		// A phase's state is one mole of it, so its properties are molar.
		h += ph.fraction * pr.h
		s += ph.fraction * pr.s
		v += ph.fraction * ph.state.v
		j := place(ph.label)
		phase[j] = [ph.fraction, ph.state.v, pr.h, pr.s]
		x[j] = ph.state.n.clone()
	}
	values := [res.beta, res.t, res.p, h, s, v]
	for k, val in values {
		finite(val, flash_names[k], res.t, res.p)!
	}
	// A phase's values need no check of their own: each enters the whole's
	// (its fraction, β or 1 − β), so one that isn't finite makes it so.
	return FlashPoint{values, phase, x, res.phases.len}
}

// reflux_flash flashes many feeds.
@[export: 'reflux_flash']
pub fn reflux_flash(fluid i64, spec i32, n i64, a &f64, a_len i64, b &f64, b_len i64, z &f64, z_rows i64, out &f64, phase &f64, x &f64, n_phases &i32, status &i32, buf &char, buf_len i32) i32 {
	r := enter()
	defer {
		leave(r)
	}
	s := setup_of(fluid) or { return failed(err, buf, buf_len) }
	if spec !in flash_specs.values() {
		mut known := []string{}
		for name, code in flash_specs {
			known << 'REFLUX_FLASH_${name} (${code})'
		}
		return fail(bad_argument, buf, buf_len, 'no flash ${spec}: ${known.join(', ')}')
	}
	pts := check_points(n, [voidptr(a), b, z, out, phase, x, n_phases, status], [
		'a',
		'b',
		'z',
		'out',
		'phase',
		'x',
		'n_phases',
		'status',
	]) or { return failed(err, buf, buf_len) }
	pts.check(a_len, 'a') or { return failed(err, buf, buf_len) }
	pts.check(b_len, 'b') or { return failed(err, buf, buf_len) }
	pts.check(z_rows, 'z') or { return failed(err, buf, buf_len) }
	// TV and UV minimise F(T, V, n) (M3's D5), which a γ–φ fluid and IF97
	// haven't (M6's D3, M5b's D14): the spec is one the fluid can't take.
	if spec in [flash_tv, flash_uv] {
		_ := s.fluid.helmholtz() or {
			name := if spec == flash_tv { 'TV' } else { 'UV' }
			return fail(bad_argument, buf, buf_len, 'a ${name} flash needs F(T, V, n): ${err.msg()}')
		}
	}
	nc := s.records.len
	nn := int(n)
	mut reasons := Reasons{}
	for i in 0 .. nn {
		zr := row(z_rows, i) * nc
		zi := []f64{len: nc, init: unsafe { z[zr + index] }}
		res := flash_point(spec, s.fluid, unsafe { a[row(a_len, i)] }, unsafe { b[row(b_len, i)] },
			zi) or {
			reasons.add(err)
			unsafe {
				for k in 0 .. n_flash {
					out[k * nn + i] = math.nan()
				}
				for k in 0 .. n_phase {
					for j in 0 .. n_places {
						phase[(k * nn + i) * n_places + j] = math.nan()
					}
				}
				for c in 0 .. n_places * nc {
					x[i * n_places * nc + c] = math.nan()
				}
				n_phases[i] = 0
				status[i] = flash_status(err)
			}
			continue
		}
		unsafe {
			for k in 0 .. n_flash {
				out[k * nn + i] = res.values[k]
			}
			for k in 0 .. n_phase {
				for j in 0 .. n_places {
					phase[(k * nn + i) * n_places + j] = res.phase[j][k]
				}
			}
			for j in 0 .. n_places {
				for c in 0 .. nc {
					x[(i * n_places + j) * nc + c] = res.x[j][c]
				}
			}
			n_phases[i] = i32(res.n_phases)
			status[i] = point_ok
		}
	}
	write_message(buf, buf_len, reasons.first)
	return ok
}
