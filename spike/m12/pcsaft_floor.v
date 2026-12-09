// M12 step 4: D6's floor for PC-SAFT, from every compound reflux will
// carry. Gross and Sadowski's records (2001, 2002) for the compounds reflux
// has, then Esper et al.'s for the rest of reflux's compounds without a
// dipole (D7 as amended): each pure fluid's every volume root by a brute-
// force scan, as eos/pcsaft_test.v's test_roots_by_scan, at 0.20 to 0.40 of
// its Tc (ChemSep's) by 0.01 and 0.45 to 1.20 by 0.05, 1 kPa to 100 MPa,
// against the solvers' stable root, on the model without its floor.
//
//     v -prod -cc gcc run spike/m12/pcsaft_floor.v FEOS_DIR
//
// FEOS_DIR holds FeOS's feos_gross2001.json, feos_gross2002.json and
// feos_esper2023.json (Apache-2.0; tools/gen_m12_pcsaft.py). It prints each
// compound's highest Tr with a miss, the count of states with no root at
// or above eos.pcsaft_tr_floor, and the highest miss of all.
module main

import components
import eos
import math
import os
import thermo
import x.json2

struct Unfloored {
	m &eos.PcSaft
}

fn (u Unfloored) components() []thermo.Component {
	return u.m.components()
}

fn (u Unfloored) min_volume(n []f64) f64 {
	return u.m.min_volume(n)
}

fn (u Unfloored) volume_function(t f64, n []f64) thermo.VolumeFunction {
	return u.m.volume_function(t, n)
}

fn (u Unfloored) residual(t f64, v f64, n []f64) thermo.Residual {
	return u.m.residual(t, v, n)
}

fn (u Unfloored) residual2(t f64, v f64, n []f64) thermo.Residual2 {
	return u.m.residual2(t, v, n)
}

struct Rec {
	name   string
	cas    string
	source string
	m      f64
	sigma  f64
	eps    f64
	na     int
	nb     int
	eps_ab f64
	kappa  f64
}

fn num(a json2.Any) f64 {
	return a.f64()
}

fn records(path string, source string) ![]Rec {
	mut out := []Rec{}
	for item in json2.decode[json2.Any](os.read_file(path)!)!.as_array() {
		r := item.as_map()
		id := r['identifier'] or { continue }.as_map()
		if mu := r['mu'] {
			if mu.f64() != 0.0 {
				continue // a dipole: refused (D7)
			}
		}
		mut rec := Rec{
			name:   (id['name'] or { json2.Any('') }).str()
			cas:    (id['cas'] or { json2.Any('') }).str()
			source: source
			m:      num(r['m'] or { continue })
			sigma:  num(r['sigma'] or { continue })
			eps:    num(r['epsilon_k'] or { continue })
		}
		if sites := r['association_sites'] {
			arr := sites.as_array()
			if arr.len > 0 {
				s := arr[0].as_map()
				rec = Rec{
					...rec
					na:     int(num(s['na'] or { json2.Any(0.0) }))
					nb:     int(num(s['nb'] or { json2.Any(0.0) }))
					eps_ab: num(s['epsilon_k_ab'] or { json2.Any(0.0) })
					kappa:  num(s['kappa_ab'] or { json2.Any(0.0) })
				}
			}
		}
		out << rec
	}
	return out
}

fn g_res(m &eos.PcSaft, t f64, v f64, p f64) f64 {
	f := m.residual(t, v, [1.0]).f
	z := p * v / (thermo.r_gas * t)
	return f + z - 1.0 - math.log(z)
}

fn main() {
	dir := os.args[1] or {
		eprintln('usage: pcsaft_floor FEOS_DIR')
		exit(2)
	}
	db := components.open(components.data_root(), [])!
	mut taken := map[string]bool{}
	mut recs := []Rec{}
	for f in ['feos_gross2001.json', 'feos_gross2002.json', 'feos_esper2023.json'] {
		source := if f.contains('esper') { 'Esper' } else { 'Gross and Sadowski' }
		for r in records(os.join_path(dir, f), source)! {
			if taken[r.cas] {
				continue
			}
			db.find(r.cas) or { continue }
			taken[r.cas] = true
			recs << r
		}
	}
	mut trs := []f64{}
	for i in 0 .. 21 {
		trs << 0.20 + 0.01 * f64(i)
	}
	for i in 0 .. 16 {
		trs << 0.45 + 0.05 * f64(i)
	}
	mut worst := 0.0
	mut worst_name := ''
	mut rootless := 0
	mut states := 0
	mut multi := 0
	mut by_source := map[string]int{}
	for r in recs {
		rec := db.find(r.cas)!
		tc := rec.constants.tc or { continue }
		by_source[r.source]++
		m := eos.pcsaft([
			eos.PcSaftComponent{
				comp:  thermo.Component{r.name, tc, 1e6, 0.0, 0.1}
				m:     r.m
				sigma: r.sigma
				eps:   r.eps
				assoc: eos.AssocComponent{eos.Sites{r.na, r.nb, 0}, r.eps_ab, r.kappa}
			},
		], [], []) or {
			println('${r.name} (${r.cas}): refused: ${err}')
			continue
		}
		u := Unfloored{&m}
		vmin := m.min_volume([1.0])
		grid := []f64{len: 1000, init: vmin + vmin * 1e-7 * math.pow(100.0 / (vmin * 1e-7),
			f64(index) / 999.0)}
		mut miss := 0.0
		for tr in trs {
			t := tr * tc
			pv := grid.map(thermo.pressure(u, t, it, [1.0]))
			for ip in 0 .. 21 {
				p := math.pow(10.0, 3.0 + 0.25 * f64(ip))
				mut roots := []f64{}
				for i in 1 .. grid.len {
					if pv[i - 1] > p && pv[i] <= p {
						mut lo, mut hi := grid[i - 1], grid[i]
						for _ in 0 .. 200 {
							mid := 0.5 * (lo + hi)
							if thermo.pressure(u, t, mid, [1.0]) > p {
								lo = mid
							} else {
								hi = mid
							}
							if hi - lo <= 1e-15 * hi {
								break
							}
						}
						roots << 0.5 * (lo + hi)
					}
				}
				states++
				if roots.len == 0 {
					if tr >= eos.pcsaft_tr_floor {
						rootless++
						println('${r.name}: no root at Tr ${tr}, ${p} Pa')
					}
					continue
				}
				if roots.len > 1 {
					multi++
				}
				mut best := roots[0]
				for x in roots {
					if g_res(&m, t, x, p) < g_res(&m, t, best, p) {
						best = x
					}
				}
				st := thermo.solve_tp(u, t, p, [1.0], .stable) or {
					miss = math.max(miss, tr)
					continue
				}
				if math.abs(st.v - best) > 1e-8 * best {
					miss = math.max(miss, tr)
				}
			}
		}
		if miss > worst {
			worst = miss
			worst_name = r.name
		}
		if miss >= eos.pcsaft_tr_floor - 0.05 {
			println('${r.name} (${r.source}): highest miss at Tr ${miss:.2f}')
		}
	}
	println('${recs.len} compounds ${by_source}, ${states} states, ${multi} with more than one root')
	println('highest Tr with a miss: ${worst:.2f} (${worst_name}); states with no root at or above the floor (${eos.pcsaft_tr_floor}): ${rootless}')
}
