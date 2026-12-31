// probe_fast: PC-SAFT as it is against eos/fast.v, on one gas with no kij.
module main

import eos
import flash
import math
import thermo
import time

fn median(a []f64) f64 {
	mut b := a.clone()
	b.sort()
	return b[b.len / 2]
}

fn comp(name string, tc f64, pc f64, w f64, m f64, s f64, e f64) eos.PcSaftComponent {
	return eos.PcSaftComponent{
		comp:  thermo.Component{
			name:  name
			mw:    30.0
			tc:    tc
			pc:    pc
			omega: w
		}
		m:     m
		sigma: s
		eps:   e
	}
}

fn worst(a f64, b f64) f64 {
	return math.abs(a - b) / math.max(math.abs(a), 1e-300)
}

fn main() {
	slow := eos.pcsaft([
		comp('nitrogen', 126.2, 3.394e6, 0.0403, 1.2053, 3.3130, 90.96),
		comp('methane', 190.56, 4.599e6, 0.0115, 1.0, 3.7039, 150.03),
		comp('ethane', 305.32, 4.872e6, 0.0995, 1.6069, 3.5206, 191.42),
		comp('propane', 369.83, 4.248e6, 0.1523, 2.0020, 3.6184, 208.11),
		comp('n-butane', 425.12, 3.796e6, 0.2002, 2.3316, 3.7086, 222.88),
	], [], []) or { panic(err) }
	quick := eos.fast(slow)
	z := [0.02, 0.85, 0.07, 0.04, 0.02]
	states := [[200.0, 3e6], [220.0, 4e6], [180.0, 1e6]]
	// the same numbers?
	mut w := [5]f64{}
	for t in [150.0, 200.0, 250.0, 400.0] {
		for k in [1.4, 1.8, 2.5, 5.0, 20.0, 300.0] {
			v := k * slow.min_volume(z)
			a := slow.residual(t, v, z)
			b := quick.residual(t, v, z)
			w[0] = math.max(w[0], worst(a.f, b.f))
			w[1] = math.max(w[1], worst(a.f_v, b.f_v))
			w[2] = math.max(w[2], worst(a.f_vv, b.f_vv))
			w[3] = math.max(w[3], worst(a.f_t, b.f_t))
			for i in 0 .. 5 {
				w[4] = math.max(w[4], worst(a.f_n[i], b.f_n[i]))
			}
		}
	}
	println('worst relative difference: F ${w[0]:.1e} F_V ${w[1]:.1e} F_VV ${w[2]:.1e} F_T ${w[3]:.1e} F_n ${w[4]:.1e}')
	models := [thermo.Model(slow), thermo.Model(quick)]
	for which, m in models {
		name := ['as it is', 'prototype'][which]
		v := 2.0 * m.min_volume(z)
		f := m.volume_function(200.0, z)
		reps := if which == 0 { 4000 } else { 100000 }
		mut s := 0.0
		mut t := [4][]f64{}
		for _ in 0 .. 15 {
			t0 := time.sys_mono_now()
			for r in 0 .. reps {
				s += f.at(v * (1.0 + 1e-9 * r)).f
			}
			t1 := time.sys_mono_now()
			for r in 0 .. reps / 4 {
				s += f.residual(v * (1.0 + 1e-9 * r)).f_t
			}
			t2 := time.sys_mono_now()
			for r in 0 .. reps / 4 {
				s += m.volume_function(200.0 + 1e-9 * r, z).at(v).f
			}
			t3 := time.sys_mono_now()
			t[0] << f64(t1 - t0) / reps
			t[1] << f64(t2 - t1) / (reps / 4)
			t[2] << f64(t3 - t2) / (reps / 4)
			t4 := time.sys_mono_now()
			for st in states {
				s += flash.pt(thermo.by_roots(m), st[0], st[1], z) or { panic(err) }.beta
			}
			t[3] << f64(time.sys_mono_now() - t4) / 3e3
		}
		println('${name}: at ${median(t[0]):.0f} ns, residual ${median(t[1]):.0f} ns, a new T and n then at ${median(t[2]):.0f} ns, PT flash ${median(t[3]):.1f} us (${s:.3g})')
		for st in states {
			println('  beta ${flash.pt(thermo.by_roots(m), st[0], st[1], z) or { panic(err) }.beta}')
		}
	}
}
