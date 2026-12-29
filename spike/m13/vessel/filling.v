module main

import components
import numeric
import spike.m13.phasediff
import time

// filling heats a closed vessel of propane and n-butane, 97% liquid, at a
// steady rate: the liquid swells until it fills the vessel, and P then leaps.
//
//     vessel filling TOLERANCE
fn filling(tol f64) ! {
	db := components.load_default()!
	fl := db.fluid(.pr, ['propane', 'n-butane'])!
	c := Case{'', fl, [0.5, 0.5], 298.15, 5.74e5, -1.0}
	_, _, both, p := at(c, c.t, c.p)!
	mut phases := []phasediff.Eval{}
	mut n, mut u, volume := [0.0, 0.0], 0.0, 0.1
	for ph in both {
		amount := (if ph.label == .vapor { 0.03 } else { 0.97 }) * volume / ph.v
		e := phasediff.evaluate(fl, c.t, p, ph.n.map(it * amount), root_of(ph.label), ph.label)!
		phases << e
		n[0] += e.n[0]
		n[1] += e.n[1]
		u += e.h - p * e.v
	}
	mut y := [u / 1e6, n[0], n[1]]
	mut start := Held{c.t, p, phases, 0, 0}
	for q in [5000.0, -5000.0] {
		mut d := Drum{
			k:     Vessel{fl, volume}
			q:     q
			scale: 1e6
			last:  start
		}
		t0 := time.sys_mono_now()
		s := numeric.rodas4(mut d, 0.0, y, 1200.0, rtol: tol, atol: tol, record: true, hmax: 60.0)!
		ms := f64(time.sys_mono_now() - t0) / 1e6
		calls := d.calls
		// Its states again, each from the one before.
		d.last = start
		mut was := start
		for j, tj in s.ts {
			h := d.hold(s.ys[j])!
			if h.phases.len != was.phases.len || j == s.ts.len - 1 {
				println('  ${tj:.0f} s: ${h.phases.len} phases, ${h.t:.3f} K, ${h.p / 1e5:.2f} bar; the step before, ${was.phases.len}, ${was.t:.3f} K, ${was.p / 1e5:.2f} bar')
			}
			was = h
		}
		println('${if q > 0.0 { 'heated' } else { 'cooled' }} at ${tol}: ${s.steps} steps, ${s.rejected} rejected, ${calls} states, ${ms:.0f} ms')
		y = s.ys.last().clone()
		start = was
	}
	println('back to ${start.t - c.t:.1e} K and ${start.p / p - 1.0:.1e} of P from where it began')
}
