// M13 step 0: a flash's exact derivatives (spike/m13/phasediff) against
// central differences of the flash itself, and their cost beside its own.
//
//     v -prod -cc gcc run spike/m13/derivs [CASE]
//
// A case's name, or part of it, runs that case alone. It's run from the
// repository root. Not part of the simulator.
module main

import components
import flash
import math
import numeric
import os
import spike.m13.phasediff { Spec }
import thermo
import time

struct Case {
	name string
	fl   thermo.Fluid
	z    []f64
	t    f64
	p    f64
}

// answer is what the derivatives are of: each phase's amounts and enthalpy, T
// and P, as one list.
fn answer(fl thermo.Fluid, r flash.FlashResult, total f64) []f64 {
	mut out := []f64{}
	for ph in r.phases {
		if ph.fraction > 0.0 {
			out << ph.state.n.map(it * ph.fraction * total)
			out << fl.props(ph.state).h * ph.fraction * total
		}
	}
	out << r.t
	out << r.p
	return out
}

fn run(fl thermo.Fluid, specs [2]Spec, n []f64, a f64, b f64, t0 f64) !flash.FlashResult {
	f := numeric.sum(n)
	z := n.map(it / f)
	return match specs[1] {
		.t { flash.pt(fl.model, b, a, z)! }
		.h { flash.ph(fl, a, b / f, z, estimate: t0)! }
		.s { flash.ps(fl, a, b / f, z, estimate: t0)! }
		.beta { flash.pvf(fl.model, a, b, z)! }
		else { error('no flash') }
	}
}

fn compare(c Case, specs [2]Spec) !string {
	fl := c.fl
	nc := c.z.len
	n := c.z.map(it * 2.0)
	r0 := flash.pt(fl.model, c.t, c.p, c.z)!
	phases := phasediff.of_flash(fl, r0, 2.0)!
	mut whole := 0.0
	for ph in phases {
		whole += if specs[1] == .s { ph.s } else { ph.h }
	}
	b := match specs[1] {
		.t { c.t }
		.beta { r0.beta }
		else { whole }
	}
	if specs[1] == .beta && phases.len < 2 {
		return error('one phase')
	}
	r := run(fl, specs, n, c.p, b, c.t)!
	mut t_flash, mut t_derivs := 1e99, 1e99
	mut d := phasediff.Derivs{}
	for _ in 0 .. 7 {
		s0 := time.sys_mono_now()
		run(fl, specs, n, c.p, b, c.t)!
		s1 := time.sys_mono_now()
		d = phasediff.derivs(phasediff.of_flash(fl, r, 2.0)!, r.t, r.p, specs, r.beta)!
		s2 := time.sys_mono_now()
		t_flash = math.min(t_flash, f64(s1 - s0) / 1e3)
		t_derivs = math.min(t_derivs, f64(s2 - s1) / 1e3)
	}
	base := answer(fl, r, 2.0)
	mut worst, mut own := 0.0, 0.0
	for q in 0 .. nc + 2 {
		x := if q < nc {
			n[q]
		} else if q == nc {
			c.p
		} else {
			b
		}
		// A β's change is of the vapour's moles, β·F at F fixed.
		h := if q < nc { 1e-4 * n[q] } else { 1e-5 * math.max(math.abs(x), 0.1) }
		mut side := [][]f64{}
		for k in [1.0, -1.0, 0.5, -0.5] {
			mut m := n.clone()
			mut pa, mut pb := c.p, b
			if q < nc {
				m[q] += k * h
			} else if q == nc {
				pa += k * h
			} else {
				pb += k * h
			}
			side << answer(fl, run(fl, specs, m, pa, pb, c.t)!, numeric.sum(m))
		}
		mut mine := []f64{}
		for k in 0 .. d.dn.len {
			for i in 0 .. nc {
				mine << d.dn[k][i * d.inputs + q]
			}
			mine << d.dh[k][q]
		}
		mine << d.dt[q]
		mine << d.dp[q]
		if side.any(it.len != mine.len) {
			return error('its phases change within the difference')
		}
		for i, got in mine {
			one, two := (side[0][i] - side[1][i]) / (2.0 * h), (side[2][i] - side[3][i]) / h
			want := (4.0 * two - one) / 3.0
			got_ := if specs[1] == .beta && q == nc + 1 { got * 2.0 } else { got }
			// Relative to the entry, or to a change of one part in one of it all.
			size := math.max(math.abs(want), 1e-3 * math.abs(base[i] / x))
			worst = math.max(worst, math.abs(got_ - want) / size)
			own = math.max(own, math.abs(two - one) / size)
		}
	}
	return '${phases.len} phases, off differences by ${worst:.1e} (theirs, h against h/2: ${own:.1e}); flash ${t_flash:.0f} µs, derivatives ${t_derivs:.1f} µs, ${100.0 * t_derivs / t_flash:.1f}%'
}

fn main() {
	db := components.load_default()!
	gas := ['methane', 'ethane', 'propane', 'n-butane', 'n-pentane']
	ten := ['nitrogen', 'methane', 'carbon dioxide', 'ethane', 'propane', 'isobutane', 'n-butane',
		'isopentane', 'n-pentane', 'n-hexane']
	pr := db.fluid(.pr, gas)!
	z := [0.7, 0.1, 0.08, 0.07, 0.05]
	z10 := [0.02, 0.6, 0.03, 0.1, 0.08, 0.03, 0.05, 0.03, 0.03, 0.03]
	cases := [
		Case{'PR, 5, gas', pr, z, 400.0, 30e5},
		Case{'PR, 5, split', pr, z, 230.0, 30e5},
		Case{'PR, 10, split', db.fluid(.pr, ten)!, z10, 250.0, 30e5},
		Case{'NRTL, 2, liquid', db.gamma_phi(['ethanol', 'water'])!.fluid, [0.3, 0.7], 300.0, 101325.0},
		Case{'NRTL, 2, split', db.gamma_phi(['ethanol', 'water'])!.fluid, [0.3, 0.7], 356.0, 101325.0},
		Case{'CPA, 2, split', db.cpa(['methanol', 'water'])!.fluid, [0.4, 0.6], 350.0, 1e5},
		Case{'PR, 3, three phases', db.fluid(.pr, ['methane', 'n-hexane', 'water'])!, [0.3, 0.3,
			0.4], 300.0, 10e5},
	]
	for c in cases {
		if os.args.len > 1 && !c.name.contains(os.args[1]) {
			continue
		}
		for specs in [[Spec.p, .t]!, [Spec.p, .h]!, [Spec.p, .s]!, [Spec.p, .beta]!] {
			name := 'P${specs[1]}'
			if line := compare(c, specs) {
				println('${c.name}, ${name}: ${line}')
			} else {
				println('${c.name}, ${name}: ${err.msg()}')
			}
			flush_stdout()
		}
	}
}
