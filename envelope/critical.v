// Package envelope is M12's phase diagrams: a composition's critical points
// (D13), its P–T envelope (D14), a pure fluid's saturation line, and a
// binary's P–x–y and T–x–y diagrams with their azeotropes (D15), each traced
// by numeric.continuation (D12). It uses flash, thermo and numeric, and
// nothing imports it until bundle E (D2).
module envelope

import flash
import math
import numeric.continuation
import quantity
import thermo

// Critical is one critical point of a composition: Heidemann and Khalil's
// two conditions met.
pub struct Critical {
pub:
	t f64   // K
	p f64   // Pa
	v f64   // molar volume, m³/mol
	z []f64 // the composition, mole fractions
	// the conditions at the answer: B̃'s smallest eigenvalue, and the cubic
	// form along its eigenvector
	lambda f64
	cubic  f64
	scale  f64 // Σᵢ|Δnᵢ|³/zᵢ², C's own size
	// stable says a stability test at (T, P, z) finds no other phase: a
	// critical point of the fluid. One inside a two-phase region (a
	// mixture's second, say) is a point of the equations, unstable.
	stable bool
}

// CriticalParams are critical_points' options.
@[params]
pub struct CriticalParams {
pub:
	// the temperatures, as fractions of Σzᵢ·Tcᵢ, at which the spinodal's
	// starts are scanned for in V
	scan []f64 = [0.45, 0.6, 0.75, 0.9]
	// a spinodal traced above this many times Σzᵢ·Tcᵢ is left
	t_max f64 = 5.0
}

// critical_points is every critical point of composition z a model's
// spinodal reaches (D13 in Michelsen's tangent-plane form, Michelsen and
// Mollerup chapter 12): with n = z and B̃ᵢⱼ = √(zᵢzⱼ)·∂²(A/RT)/∂nᵢ∂nⱼ at
// fixed T and V, δᵢⱼ + √(zᵢzⱼ)·Fᵢⱼ, the smallest eigenvalue λ₁ of B̃ is zero
// (the spinodal) and the cubic form along Δnᵢ = √zᵢ·uᵢ, u its eigenvector,
//
//     C = Σᵢⱼₖ ∂³(A/RT)/∂nᵢ∂nⱼ∂nₖ ΔnᵢΔnⱼΔnₖ = −Σᵢ Δnᵢ³/zᵢ² + d/ds(Δnᵀ F_nn(n + sΔn) Δn),
//
// is zero too (the critical point on it). The last derivative, F's third,
// is by central differences extrapolated by Richardson's rule.
//
// The spinodal λ₁(T, V) = 0 is traced in (ln T, ln V) by continuation from
// each point a scan in V finds at the scan's temperatures, both ways, until
// it falls below 0.9 of the scan's T, rises above t_max, or leaves V's
// range, and each sign change of C along it is located on it: every critical
// point on the branches the scans start on, sorted by T, each with whether
// it's stable. A branch met only where two cross (near the covolume, where
// λ₁ is zero twice) is followed or not by the trace's steps.
pub fn critical_points(model thermo.Model, z []f64, params CriticalParams) ![]Critical {
	sp := spinodal_of(model, z)!
	if params.scan.len == 0 || !(params.t_max > 0.0) {
		return refuse('critical point', 'it needs scan temperatures and a positive t_max')
	}
	mut found := []Critical{}
	mut traced := [][]f64{} // every point traced so far, [ln T, ln V]
	for frac in params.scan {
		if !(frac > 0.0) || !math.is_finite(frac) {
			return refuse('critical point', 'a scan temperature of ${frac}·Tpc')
		}
		t0 := frac * sp.tpc
		if model is thermo.Branches {
			if model.branches(t0, sp.n).no_state {
				continue
			}
		}
		for x0 in sp.scan(t0) {
			// a start on a branch already traced both ways from another
			// (each crosses the later scans' temperatures too) adds nothing
			if on_traced(traced, x0, sp.direction(x0)) {
				continue
			}
			for forward in [true, false] {
				mut c := Spinodal{
					sp:   sp
					t_lo: 0.9 * t0
					t_hi: params.t_max * sp.tpc
					v_lo: math.log(1.0001 * sp.vmin)
					v_hi: math.log(1e5 * sp.vmin)
				}
				tr := continuation.trace(mut c, x0, 0, forward,
					step:     0.05
					max_step: 0.1
					tol:      1e-12
				) or {
					continue
				}
				for p in tr.points {
					traced << p.x
				}
				traced << [math.inf(1), math.inf(1)] // a break between traces
				for pair in c.brackets(tr.points) {
					a, b := pair[0], pair[1]
					p := continuation.locate(mut c, a, b, CubicEvent{sp}, tol: 1e-12) or { continue }
					cr := sp.critical(math.exp(p.x[0]), math.exp(p.x[1])) or { continue }
					// C jumps where λ₁ meets the next eigenvalue and its
					// vector turns: a sign change there isn't a zero
					if !(math.abs(cr.cubic) <= 1e-8 * cr.scale) {
						continue
					}
					if !found.any(math.abs(it.t / cr.t - 1.0) < 1e-7
						&& math.abs(it.v / cr.v - 1.0) < 1e-6) {
						found << cr
					}
				}
			}
		}
	}
	found.sort(a.t < b.t)
	return found
}

// on_traced says x lies within 2e-3 (in ln T and ln V) of a segment
// between consecutive points traced, the segment along d, the spinodal's
// direction at x: on that branch, where the steps are at most 0.1 long and
// their chords' sagitta about h²κ/8. Two branches can lie 0.01 apart near
// the covolume, and cross there (methane–H₂S's): one crossing x runs
// across, not along.
fn on_traced(traced [][]f64, x []f64, d []f64) bool {
	for i in 1 .. traced.len {
		a, b := traced[i - 1], traced[i]
		dx, dy := b[0] - a[0], b[1] - a[1]
		l2 := dx * dx + dy * dy
		if !math.is_finite(l2) {
			continue // the break between two traces
		}
		mut u := if l2 > 0.0 { ((x[0] - a[0]) * dx + (x[1] - a[1]) * dy) / l2 } else { 0.0 }
		u = math.max(0.0, math.min(1.0, u))
		if math.hypot(a[0] + u * dx - x[0], a[1] + u * dy - x[1]) < 2e-3
			&& math.abs(dx * d[1] - dy * d[0]) < 0.1 * math.sqrt(l2) {
			return true
		}
	}
	return false
}

// SpinodalModel is a composition's model and what its spinodal needs.
struct SpinodalModel {
	model   thermo.Model
	n       []f64 // z, normalised
	present []int // the components with zᵢ > 0
	tpc     f64   // Σzᵢ·Tcᵢ
	vmin    f64   // the model's smallest molar volume at n
}

fn spinodal_of(model thermo.Model, z []f64) !SpinodalModel {
	comps := model.components()
	if z.len != comps.len {
		return refuse('critical point', '${z.len} mole fractions for ${comps.len} components')
	}
	mut sum := 0.0
	for x in z {
		if !(x >= 0.0) || !math.is_finite(x) {
			return refuse('critical point', 'a mole fraction of ${x}')
		}
		sum += x
	}
	if !(sum > 0.0) {
		return refuse('critical point', 'the composition is empty')
	}
	n := z.map(it / sum)
	present := []int{len: n.len, init: index}.filter(n[it] > 0.0)
	mut tpc := 0.0
	for i in present {
		tpc += n[i] * comps[i].tc
	}
	vmin := model.min_volume(n)
	if !(vmin > 0.0) || !math.is_finite(vmin) {
		return refuse('critical point', 'the model has no smallest volume at z')
	}
	return SpinodalModel{
		model:   model
		n:       n
		present: present
		tpc:     tpc
		vmin:    vmin
	}
}

// Criticality is λ₁, its eigenvector as Δn, and C at (T, V).
struct Criticality {
	lambda f64
	dn     []f64
	cubic  f64
	scale  f64
}

// matrix is B̃ over the present components at (T, V).
fn (sp SpinodalModel) matrix(t f64, v f64) []f64 {
	r := sp.model.residual2(t, v, sp.n)
	nc := sp.n.len
	np := sp.present.len
	mut b := []f64{len: np * np}
	for a, i in sp.present {
		for c, j in sp.present {
			b[a * np + c] = math.sqrt(sp.n[i] * sp.n[j]) * r.f_nn[i * nc + j]
		}
		b[a * np + a] += 1.0
	}
	return b
}

fn (sp SpinodalModel) lambda(t f64, v f64) f64 {
	l, _ := smallest_eigen(sp.matrix(t, v), sp.present.len)
	return l
}

// quadratic is Δnᵀ F_nn(T, V, n + sΔn) Δn.
fn (sp SpinodalModel) quadratic(t f64, v f64, dn []f64, s f64) f64 {
	nc := sp.n.len
	mut n := sp.n.clone()
	for i in 0 .. nc {
		n[i] += s * dn[i]
	}
	r := sp.model.residual2(t, v, n)
	mut q := 0.0
	for i in sp.present {
		for j in sp.present {
			q += dn[i] * dn[j] * r.f_nn[i * nc + j]
		}
	}
	return q
}

fn (sp SpinodalModel) criticality(t f64, v f64) Criticality {
	l, u := smallest_eigen(sp.matrix(t, v), sp.present.len)
	nc := sp.n.len
	mut dn := []f64{len: nc}
	mut hmax := 1.0
	for a, i in sp.present {
		dn[i] = math.sqrt(sp.n[i]) * u[a]
		if dn[i] != 0.0 {
			hmax = math.min(hmax, sp.n[i] / math.abs(dn[i]))
		}
	}
	// F's third derivative along Δn: central differences at h and h/2,
	// extrapolated, h a thousandth of the way to a component's running out
	h := 1e-3 * hmax
	d1 := (sp.quadratic(t, v, dn, h) - sp.quadratic(t, v, dn, -h)) / (2.0 * h)
	d2 := (sp.quadratic(t, v, dn, 0.5 * h) - sp.quadratic(t, v, dn, -0.5 * h)) / h
	mut c := (4.0 * d2 - d1) / 3.0
	mut scale := 0.0
	for i in sp.present {
		c -= dn[i] * dn[i] * dn[i] / (sp.n[i] * sp.n[i])
		scale += math.abs(dn[i] * dn[i] * dn[i]) / (sp.n[i] * sp.n[i])
	}
	return Criticality{
		lambda: l
		dn:     dn
		cubic:  c
		scale:  scale
	}
}

// scan is each spinodal point at T between 1.01 and 10⁵ times the smallest
// volume, as [ln T, ln V]: the sign changes of λ₁ on a grid in ln V, each
// bisected.
fn (sp SpinodalModel) scan(t f64) [][]f64 {
	lo := math.log(1.01 * sp.vmin)
	hi := math.log(1e5 * sp.vmin)
	steps := 240
	mut out := [][]f64{}
	mut prev_v := lo
	mut prev_l := sp.lambda(t, math.exp(lo))
	for k in 1 .. steps + 1 {
		lv := lo + (hi - lo) * f64(k) / f64(steps)
		l := sp.lambda(t, math.exp(lv))
		if math.is_finite(l) && math.is_finite(prev_l) && (l > 0.0) != (prev_l > 0.0) {
			mut a, mut b := prev_v, lv
			mut la := prev_l
			for _ in 0 .. 60 {
				mid := 0.5 * (a + b)
				lm := sp.lambda(t, math.exp(mid))
				if (lm > 0.0) == (la > 0.0) {
					a, la = mid, lm
				} else {
					b = mid
				}
			}
			out << [math.log(t), 0.5 * (a + b)]
		}
		prev_v, prev_l = lv, l
	}
	return out
}

// direction is the spinodal's unit direction at x = [ln T, ln V], at right
// angles to λ₁'s gradient there, by central differences.
fn (sp SpinodalModel) direction(x []f64) []f64 {
	t, v := math.exp(x[0]), math.exp(x[1])
	h := 1e-6
	gt := sp.lambda(t * math.exp(h), v) - sp.lambda(t * math.exp(-h), v)
	gv := sp.lambda(t, v * math.exp(h)) - sp.lambda(t, v * math.exp(-h))
	norm := math.hypot(gt, gv)
	if !(norm > 0.0) || !math.is_finite(norm) {
		return [0.0, 0.0] // no direction: never taken as on a branch
	}
	return [-gv / norm, gt / norm]
}

// critical is the answer at a located point: P, the conditions, and
// whether a stability test finds another phase at (T, P, z).
fn (sp SpinodalModel) critical(t f64, v f64) !Critical {
	c := sp.criticality(t, v)
	p := thermo.pressure(sp.model, t, v, sp.n)
	if !(p > 0.0) || !math.is_finite(p) {
		return refuse('critical point', 'P = ${quantity.said(p, .pressure)} at T = ${quantity.said(t, .temperature)}, V = ${quantity.figures(v, 6)} m³/mol')
	}
	mut stable := false
	if st := flash.stability(thermo.by_roots(sp.model), t, p, sp.n) {
		stable = st.stable
		if !stable {
			if inc := st.incipient() {
				// the critical phase itself, found again, is no other phase
				stable = inc.tm > -1e-9
			}
		}
	}
	return Critical{
		t:      t
		p:      p
		v:      v
		z:      sp.n.clone()
		lambda: c.lambda
		cubic:  c.cubic
		scale:  c.scale
		stable: stable
	}
}

// Spinodal is λ₁(T, V) = 0 as a curve in x = [ln T, ln V], its Jacobian by
// central differences, with C and its scale at each point kept for the
// critical points.
struct Spinodal {
	sp   SpinodalModel
	t_lo f64
	t_hi f64
	v_lo f64
	v_hi f64
mut:
	cubics []f64
	scales []f64
}

// brackets are the pairs of points along a traced spinodal between which C
// changes sign: first between the trace's consecutive points; then inside
// the two steps beside each point where |C|/scale is least among its
// neighbours with C of one sign on all three, each step sampled at its
// eighths (continuation.between). Two zeros close together, or a zero and
// one of C's jumps where eigenvalues cross, can lie inside one step with C
// of one sign at its ends: near a composition's largest x on a binary's
// critical curve, where its two critical points meet (methane–n-decane's
// at x₁ 0.90 on PR, 0.91 on PC-SAFT, ThermoC's crit2 found them; step 16).
// The trace's own pairs come first, so what they find keeps its place.
fn (mut c Spinodal) brackets(points []continuation.Point) [][]continuation.Point {
	mut out := [][]continuation.Point{}
	n := points.len
	for i in 1 .. n {
		ca, cb := c.cubics[i - 1], c.cubics[i]
		if math.is_finite(ca) && math.is_finite(cb) && (ca > 0.0) != (cb > 0.0) {
			out << [points[i - 1], points[i]]
		}
	}
	for i in 1 .. n - 1 {
		r := [c.cubics[i - 1] / c.scales[i - 1], c.cubics[i] / c.scales[i],
			c.cubics[i + 1] / c.scales[i + 1]]
		if !r.all(math.is_finite(it)) || !((r[0] > 0.0) == (r[1] > 0.0) && (r[1] > 0.0) == (r[2] > 0.0)) {
			continue
		}
		if !(math.abs(r[1]) <= math.abs(r[0]) && math.abs(r[1]) <= math.abs(r[2])) {
			continue
		}
		for j in [i - 1, i] {
			a, b := points[j], points[j + 1]
			mut prev := a
			mut c_prev := c.cubics[j]
			for k in 1 .. 9 {
				mut p := b
				if k < 8 {
					p = continuation.between(mut c, a, b, f64(k) / 8.0, tol: 1e-12) or { break }
				}
				cp := if k < 8 { CubicEvent{c.sp}.at(p.x, p.tangent) } else { c.cubics[j + 1] }
				if math.is_finite(cp) && math.is_finite(c_prev) && (cp > 0.0) != (c_prev > 0.0) {
					out << [prev, p]
				}
				prev, c_prev = p, cp
			}
		}
	}
	return out
}

fn (mut c Spinodal) eval(x []f64, mut f []f64, mut jac []f64) ! {
	if !(x[1] > c.v_lo) || !math.is_finite(x[0]) || !math.is_finite(x[1]) {
		return error('V below the smallest the scan allows')
	}
	t, v := math.exp(x[0]), math.exp(x[1])
	f[0] = c.sp.lambda(t, v)
	h := 1e-6
	jac[0] = (c.sp.lambda(t * math.exp(h), v) - c.sp.lambda(t * math.exp(-h), v)) / (2.0 * h)
	jac[1] = (c.sp.lambda(t, v * math.exp(h)) - c.sp.lambda(t, v * math.exp(-h))) / (2.0 * h)
}

fn (mut c Spinodal) accept(p continuation.Point) ?string {
	t, v := math.exp(p.x[0]), math.exp(p.x[1])
	cr := c.sp.criticality(t, v)
	c.cubics << cr.cubic
	c.scales << cr.scale
	if !(t >= c.t_lo) {
		return 'below the scan'
	}
	if !(t <= c.t_hi) {
		return 'above ${quantity.said(c.t_hi, .temperature)}'
	}
	if !(p.x[1] > c.v_lo) || !(p.x[1] < c.v_hi) {
		return 'V outside the scan'
	}
	if c.cubics.len > 2000 {
		return 'too long'
	}
	return none
}

// CubicEvent is C along the spinodal.
struct CubicEvent {
	sp SpinodalModel
}

fn (e CubicEvent) at(x []f64, _ []f64) f64 {
	return e.sp.criticality(math.exp(x[0]), math.exp(x[1])).cubic
}
