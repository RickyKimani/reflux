// probe_saft: where a PC-SAFT PT flash's time goes (M16's plan). A wrapper
// counts and times each call the solvers make of the model.
module main

import components
import flash
import thermo
import time

@[heap]
struct Tally {
mut:
	made   i64
	at     i64
	res    i64
	res2   i64
	t_made u64
	t_at   u64
	t_res  u64
	t_res2 u64
}

struct Counted {
	inner thermo.Model
	c     &Tally
}

struct CountedVolume {
	inner thermo.VolumeFunction
	c     &Tally
}

pub fn (m Counted) components() []thermo.Component {
	return m.inner.components()
}

pub fn (m Counted) min_volume(n []f64) f64 {
	return m.inner.min_volume(n)
}

pub fn (m Counted) volume_function(t f64, n []f64) thermo.VolumeFunction {
	mut c := unsafe { m.c }
	t0 := time.sys_mono_now()
	f := m.inner.volume_function(t, n)
	c.t_made += time.sys_mono_now() - t0
	c.made++
	return CountedVolume{f, m.c}
}

pub fn (m Counted) residual(t f64, v f64, n []f64) thermo.Residual {
	mut c := unsafe { m.c }
	t0 := time.sys_mono_now()
	r := m.inner.residual(t, v, n)
	c.t_res += time.sys_mono_now() - t0
	c.res++
	return r
}

pub fn (m Counted) residual2(t f64, v f64, n []f64) thermo.Residual2 {
	mut c := unsafe { m.c }
	t0 := time.sys_mono_now()
	r := m.inner.residual2(t, v, n)
	c.t_res2 += time.sys_mono_now() - t0
	c.res2++
	return r
}

fn (f CountedVolume) at(v f64) thermo.VolumeDerivs {
	mut c := unsafe { f.c }
	t0 := time.sys_mono_now()
	r := f.inner.at(v)
	c.t_at += time.sys_mono_now() - t0
	c.at++
	return r
}

fn (f CountedVolume) residual(v f64) thermo.Residual {
	mut c := unsafe { f.c }
	t0 := time.sys_mono_now()
	r := f.inner.residual(v)
	c.t_res += time.sys_mono_now() - t0
	c.res++
	return r
}

fn median(a []f64) f64 {
	mut b := a.clone()
	b.sort()
	return b[b.len / 2]
}

fn main() {
	db := components.load_default() or { panic(err) }
	gas := ['nitrogen', 'methane', 'ethane', 'propane', 'n-butane']
	z := [0.02, 0.85, 0.07, 0.04, 0.02]
	states := [[200.0, 3e6], [220.0, 4e6], [180.0, 1e6]]
	pr := db.fluid(.pr, gas) or { panic(err) }
	saft := db.pcsaft(gas) or { panic(err) }
	cpa := db.cpa(['water', 'methanol']) or { panic(err) }
	for name, fl in {
		'PR':      pr
		'PC-SAFT': saft.fluid
		'CPA':     cpa.fluid
	} {
		m := fl.helmholtz() or { panic(err) }
		zz := if name == 'CPA' { [0.5, 0.5] } else { z }
		ss := if name == 'CPA' {
			[[350.0, 101325.0], [360.0, 101325.0], [345.0, 101325.0]]
		} else {
			states
		}
		// whole flash, uncounted
		mut us := []f64{}
		for _ in 0 .. 41 {
			t0 := time.sys_mono_now()
			for s in ss {
				_ := flash.pt(fl.model, s[0], s[1], zz) or { panic(err) }
			}
			us << f64(time.sys_mono_now() - t0) / 3e3
		}
		println('${name}: PT flash ${median(us):.1f} us')
		for s in ss {
			tally := &Tally{}
			r := flash.pt(thermo.by_roots(Counted{m, tally}), s[0], s[1], zz) or { panic(err) }
			println('  T ${s[0]} P ${s[1]} beta ${r.beta}: volume functions ${tally.made} (${f64(tally.t_made) / 1e3:.0f} us), at ${tally.at} (${f64(tally.t_at) / 1e3:.0f} us), residual ${tally.res} (${f64(tally.t_res) / 1e3:.0f} us), residual2 ${tally.res2} (${f64(tally.t_res2) / 1e3:.0f} us)')
		}
	}
}
