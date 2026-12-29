// after: what probe_fast timed, now of the models themselves (M16 steps 5 and 6): F along V,
// the first derivatives, the second, a new T and n, and a PT flash, of the gas with no kij;
// and of CPA and an associating PC-SAFT, water and methanol. Built with
// `v -prod -cc gcc -nocache -o after.exe spike/m16/pcsaft/after.v`.
module main

import eos
import flash
import thermo
import time

fn median(a []f64) f64 {
	mut b := a.clone()
	b.sort()
	return b[b.len / 2]
}

fn comp(name string, tc f64, pc f64, w f64) thermo.Component {
	return thermo.Component{
		name:  name
		mw:    30.0
		tc:    tc
		pc:    pc
		omega: w
	}
}

struct Case {
	name   string
	m      thermo.Model
	z      []f64
	states [][]f64
}

fn main() {
	gas := eos.pcsaft([
		eos.PcSaftComponent{ comp: comp('nitrogen', 126.2, 3.394e6, 0.0403), m: 1.2053, sigma: 3.3130, eps: 90.96 },
		eos.PcSaftComponent{ comp: comp('methane', 190.56, 4.599e6, 0.0115), m: 1.0, sigma: 3.7039, eps: 150.03 },
		eos.PcSaftComponent{ comp: comp('ethane', 305.32, 4.872e6, 0.0995), m: 1.6069, sigma: 3.5206, eps: 191.42 },
		eos.PcSaftComponent{ comp: comp('propane', 369.83, 4.248e6, 0.1523), m: 2.0020, sigma: 3.6184, eps: 208.11 },
		eos.PcSaftComponent{ comp: comp('n-butane', 425.12, 3.796e6, 0.2002), m: 2.3316, sigma: 3.7086, eps: 222.88 },
	], [], [])!
	water, methanol := comp('water', 647.096, 22.064e6, 0.3443), comp('methanol', 512.64, 8.097e6, 0.565)
	two := eos.scheme(.s2b)
	wet := eos.pcsaft([
		eos.PcSaftComponent{ comp: water, m: 1.0656, sigma: 3.0007, eps: 366.51, assoc: eos.AssocComponent{two, 2500.7, 0.034868} },
		eos.PcSaftComponent{ comp: methanol, m: 1.5255, sigma: 3.2300, eps: 188.90, assoc: eos.AssocComponent{two, 2899.5, 0.035176} },
	], [], [])!
	cpa := eos.cpa([
		eos.CpaComponent{ comp: water, a0: 0.12277, b: 1.4515e-5, c1: 0.67359, assoc: eos.AssocComponent{eos.scheme(.s4c), 2003.25, 0.0692} },
		eos.CpaComponent{ comp: methanol, a0: 0.40531, b: 3.0978e-5, c1: 0.43102, assoc: eos.AssocComponent{two, 2957.78, 0.0161} },
	], [], .cr1, [])!
	cases := [
		Case{'PC-SAFT, five gases', &gas, [0.02, 0.85, 0.07, 0.04, 0.02], [[200.0, 3e6], [220.0,
			4e6], [180.0, 1e6]]},
		Case{'PC-SAFT, water-methanol', &wet, [0.6, 0.4], [[350.0, 1.0e5], [352.0, 1.0e5],
			[348.0, 0.9e5]]},
		Case{'CPA, water-methanol', &cpa, [0.6, 0.4], [[350.0, 1.0e5], [352.0, 1.0e5], [348.0,
			0.9e5]]},
	]
	for c in cases {
		m := c.m
		v := 2.0 * m.min_volume(c.z)
		t := c.states[0][0]
		f := m.volume_function(t, c.z)
		reps := 20000
		mut s := 0.0
		mut ts := [5][]f64{}
		for _ in 0 .. 11 {
			t0 := time.sys_mono_now()
			for r in 0 .. reps {
				s += f.at(v * (1.0 + 1e-2 * f64(r % 10))).f
			}
			t1 := time.sys_mono_now()
			for r in 0 .. reps / 4 {
				s += f.residual(v * (1.0 + 1e-9 * r)).f_t
			}
			t2 := time.sys_mono_now()
			for r in 0 .. reps / 4 {
				s += m.volume_function(t + 1e-9 * r, c.z).at(v).f
			}
			t3 := time.sys_mono_now()
			for r in 0 .. reps / 20 {
				s += m.residual2(t + 1e-9 * r, v, c.z).f_tt
			}
			t4 := time.sys_mono_now()
			for _ in 0 .. 10 {
				for st in c.states {
					s += flash.pt(thermo.by_roots(m), st[0], st[1], c.z)!.beta
				}
			}
			t5 := time.sys_mono_now()
			ts[0] << f64(t1 - t0) / reps
			ts[1] << f64(t2 - t1) / (reps / 4)
			ts[2] << f64(t3 - t2) / (reps / 4)
			ts[3] << f64(t4 - t3) / (reps / 20)
			ts[4] << f64(t5 - t4) / 30e3
		}
		println('${c.name}: at ${median(ts[0]):.0f} ns, residual ${median(ts[1]):.0f} ns, a new T and n then at ${median(ts[2]):.0f} ns, residual2 ${median(ts[3]):.0f} ns, PT flash ${median(ts[4]):.1f} us (${s:.3g})')
		for st in c.states {
			println('  beta ${flash.pt(thermo.by_roots(m), st[0], st[1], c.z)!.beta}')
		}
	}
}
