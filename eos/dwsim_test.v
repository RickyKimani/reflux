// DWSIM 9.0.5's Lee–Kesler–Plöcker and PC-SAFT by state, and its phase
// envelope on PR (M12 step 16; criteria 1, 4 and 8): testdata/m12_dwsim.json,
// from tools/gen_m12_dwsim.py. Each is compared on DWSIM's own constants,
// and what's left is explained by what its code does differently:
// - LKP: DWSIM builds V_c,ij from each compound's own (ChemSep) V_c, where
//   Plöcker takes Z_c R T_c/P_c, and P_c,m with R = 8.314. Given each
//   compound P_c' = (0.2905 − 0.085ω)·8.314·T_c/V_c, reflux's V_c,i are
//   DWSIM's times R/8.314, a factor common to all, which leaves T_c,m and
//   gives DWSIM's P_c,m: the same model. Its H − H_ig is on R = 8.314.
// - PC-SAFT: DWSIM's number density is P/(Z k_B T) with k_B of CODATA
//   2006, so its state at P is reflux's at P·k_B/k_B(2006).
// - The envelope: DWSIM steps T and P by flashes, so its points are on the
//   line only to its flashes' tolerance.
import envelope
import eos
import flash
import json2
import math
import os
import thermo

struct DwConstants {
	name       string
	cas        string
	tc         f64
	pc         f64
	omega      f64
	vc_m3_kmol f64
	mw         f64
}

struct DwState {
	t       f64 @[json: 'T']
	p       f64 @[json: 'P']
	phase   string
	phi     []f64
	h_kj_kg f64 @[json: 'h_departure_kj_kg']
}

struct DwLkp {
	system    string
	z         []f64
	compounds []DwConstants
	kij       [][]f64
	states    []DwState
}

struct DwSaftParams {
	cas        string
	m          f64
	sigma      f64
	epsilon_k  f64
	associates bool
}

struct DwSaft {
	system     string
	z          []f64
	compounds  []DwConstants
	parameters []DwSaftParams
	kij        [][]f64
	states     []DwState
}

struct DwEnvelope {
	system    string
	z         []f64
	compounds []DwConstants
	kij       [][]f64
	bubble    [][]f64
	dew       [][]f64
	critical  [][]f64
}

struct DwData {
	lkp       []DwLkp
	pcsaft    []DwSaft
	envelopes []DwEnvelope
}

// DWSIM's R and Boltzmann's constant
const r_dwsim = 8.314
const kb_dwsim = 1.3806504e-23
const kb_si = 1.380649e-23

fn dwsim() !DwData {
	return json2.decode[DwData](os.read_file(os.join_path(@VMODROOT, 'testdata', 'm12_dwsim.json'))!)!
}

fn root_of(phase string) thermo.Root {
	return if phase == 'L' { .liquid } else { .vapor }
}

fn components_of(cs []DwConstants) []thermo.Component {
	return cs.map(thermo.Component{
		name:  it.name
		tc:    it.tc
		pc:    it.pc
		omega: it.omega
		mw:    it.mw
	})
}

// LKP: on DWSIM's constants (above), its mixture's ln φ (Σ zᵢ ln φᵢ) is
// reflux's to rounding (4.8e-13). Its V_r is Brent's, stopped at
// |ΔV_r| ≤ 1e-7 absolute, and at a root G is stationary in V, so that moves
// ln φ only at second order; H − H_ig at first (1.9e-7 of itself), and
// each ln φᵢ through its H term, −dH/(RT_c,m)·Σⱼ zⱼ ∂T_c,m (1.75e-6, the
// natural gas at 150 K). But for methane–n-decane, whose kᵢⱼ DWSIM holds
// one way round only (1.533 and 0, read as 1): its T_c,m takes their mean,
// as reflux is given here, and so do its G and H, but its ln φ takes
// ∂T_c,m/∂xⱼ as 2·Σₗ zₗ wₗⱼ, a symmetric sum's, on the matrix as it stands,
// so its ln φᵢ aren't its own G's derivatives: off by up to 1.32, Σ zᵢ
// Δln φᵢ still 0.
fn test_lkp_against_dwsim() {
	d := dwsim()!
	assert d.lkp.len == 3
	mut worst_ln_phi, mut worst_h, mut worst_sum, mut one_sided := 0.0, 0.0, 0.0, 0.0
	for s in d.lkp {
		mut comps := []thermo.Component{}
		for c in s.compounds {
			comps << thermo.Component{
				name:  c.name
				tc:    c.tc
				pc:    (0.2905 - 0.085 * c.omega) * r_dwsim * c.tc / (c.vc_m3_kmol / 1000.0)
				omega: c.omega
				mw:    c.mw
			}
		}
		mut pairs := []eos.LkpPair{}
		mut symmetric := true
		for i in 0 .. comps.len {
			for j in i + 1 .. comps.len {
				// DWSIM's T_c,m sums k_ij and k_ji, each 0 read as 1
				kij := if s.kij[i][j] == 0.0 { 1.0 } else { s.kij[i][j] }
				kji := if s.kij[j][i] == 0.0 { 1.0 } else { s.kij[j][i] }
				symmetric = symmetric && kij == kji
				pairs << eos.LkpPair{i, j, eos.constant((kij + kji) / 2.0)}
			}
		}
		assert symmetric == (s.system != 'methane-n-decane')
		m := eos.lkp(comps, pairs)!
		mut mw := 0.0
		for i, c in s.compounds {
			mw += s.z[i] * c.mw
		}
		for st in s.states {
			ph := m.phase(st.t, st.p, s.z, root_of(st.phase))!
			mut sum := 0.0
			for i, phi in st.phi {
				d_ln := ph.ln_phi[i] - math.log(phi)
				sum += s.z[i] * d_ln
				if symmetric {
					worst_ln_phi = math.max(worst_ln_phi, math.abs(d_ln))
				} else {
					one_sided = math.max(one_sided, math.abs(d_ln))
				}
			}
			worst_sum = math.max(worst_sum, math.abs(sum))
			h := m.phase_residual(ph).h * r_dwsim / thermo.r_gas // J/mol on DWSIM's R
			worst_h = math.max(worst_h, math.abs(h / (st.h_kj_kg * mw * 1e3) - 1.0))
		}
	}
	println('LKP against DWSIM: ln φ ${worst_ln_phi:.2e}, Σ z Δln φ ${worst_sum:.2e}, H − H_ig ${worst_h:.2e} of itself; methane–n-decane ln φ ${one_sided:.3f}')
	assert worst_ln_phi <= 1.8e-6
	assert worst_sum <= 1e-11
	assert worst_h <= 2.0e-7
	assert one_sided >= 0.9 && one_sided <= 1.4
}

// PC-SAFT: on DWSIM's parameters (Gross and Sadowski's) and kᵢⱼ, at its
// state's P scaled by k_B/k_B(2006), its ln φ are reflux's to 1.0e-12
// (measured; the bound leaves the compilers' rounding room): the same model,
// its Z solved to its rounding.
fn test_pcsaft_against_dwsim() {
	d := dwsim()!
	assert d.pcsaft.len == 3
	mut worst := 0.0
	for s in d.pcsaft {
		comps := components_of(s.compounds)
		mut pcs := []eos.PcSaftComponent{}
		for i, p in s.parameters {
			assert !p.associates, '${p.cas} associates'
			pcs << eos.PcSaftComponent{
				comp:  comps[i]
				m:     p.m
				sigma: p.sigma
				eps:   p.epsilon_k
			}
		}
		mut pairs := []eos.PcSaftPair{}
		for i in 0 .. comps.len {
			for j in i + 1 .. comps.len {
				if s.kij[i][j] != 0.0 {
					pairs << eos.PcSaftPair{i, j, eos.constant(s.kij[i][j])}
				}
			}
		}
		pm := thermo.by_roots(eos.pcsaft(pcs, pairs, [])!)
		for st in s.states {
			ph := pm.phase(st.t, st.p * kb_si / kb_dwsim, s.z, root_of(st.phase))!
			for i, phi in st.phi {
				worst = math.max(worst, math.abs(ph.ln_phi[i] - math.log(phi)))
			}
		}
	}
	println('PC-SAFT against DWSIM: ln φ ${worst:.2e}')
	assert worst <= 1e-11
}

// distance is how far (T, P) is from the model's bubble (side 0) or dew
// (side 1) line: the lesser of |ΔP|/P at its T and |ΔT|/T at its P, each
// solved from the point itself; none where neither converges.
fn distance(pm thermo.PhaseModel, side int, t f64, p f64, z []f64) ?f64 {
	beta := f64(side)
	mut best := math.inf(1)
	if r := flash.tvf(pm, t, beta, z, estimate: p) {
		best = math.min(best, math.abs(r.p / p - 1.0))
	}
	if r := flash.pvf(pm, p, beta, z, estimate: t) {
		best = math.min(best, math.abs(r.t / t - 1.0))
	}
	if best == math.inf(1) {
		return none
	}
	return best
}

// DWSIM's envelope on PR, on its own constants and its rounded Ωa and Ωb
// (M3's step 0): each of its points' distance from reflux's line of the
// same side. DWSIM steps T by 1 K or P by 0.25 bar, and near its critical
// point T by 0.1 K, each point a flash to its own tolerance.
// - Its first three bubble points (33–36 K, below 1e-3 Pa) are 5% off:
//   not converged (its line is reflux's to 1e-5 from 36.5 K on).
// - Above 0.9 of its critical P its points move away from reflux's
//   line, to 0.21% in T just past the cricondentherm: its flashes looser
//   where the line is flat. Its critical point is reflux's to 0.027 K and
//   0.35 K on its two mixtures.
// - Its natural gas's bubble line never leaves 22–25 K (P from 1e-11 Pa to
//   1 atm and back): a failed trace, no points to compare. Its dew line
//   runs away at its end, from 285.8 K at 8.74 MPa to 12.3 MPa: beyond
//   PR's cricondentherm (262 K) and cricondenbar (8.75 MPa), where there's
//   no dew point.
// - reflux misses one point: the bubble point at 256.6 K, where tvf's
//   Newton stops at a residual of 1.03e-12 against its 1e-12 (on the
//   exact PR it converges): carried forward.
// Held is what the envelope comparison measured, rounded up to two
// figures: numbers that can't grow.
struct Held {
	worst       [][]f64 // [side][far from the critical point, near it]
	missed      int
	unconverged int
	beyond      int
	critical_t  f64 // K
	critical_p  f64 // |ΔP|/P
}

const held = {
	'methane-ethane': Held{
		worst:       [[8.3e-7, 4.0e-4], [1.8e-7, 2.1e-3]]
		missed:      3 // reflux's bubble point at 256.6 K; two of DWSIM's
		// "dew" points at 265.7 K, below its own critical point's 265.93 K
		unconverged: 3
		beyond:      0
		critical_t:  0.027
		critical_p:  3.7e-4
	}
	'natural gas':    Held{
		worst:       [[0.0, 0.0], [2.3e-5, 5.8e-4]]
		missed:      0
		unconverged: 0
		beyond:      6
		critical_t:  0.35
		critical_p:  4.4e-3
	}
}

fn test_envelope_against_dwsim() {
	d := dwsim()!
	assert d.envelopes.len == 2
	for s in d.envelopes {
		comps := components_of(s.compounds)
		nc := comps.len
		mut kij := []f64{len: nc * nc}
		for i in 0 .. nc {
			for j in i + 1 .. nc {
				kij[i * nc + j] = s.kij[i][j]
				kij[j * nc + i] = s.kij[i][j]
			}
		}
		exact := thermo.new_cubic(.pr, comps, kij: kij)!
		m := thermo.Cubic{
			...exact
			ac: comps.map(0.45724 * thermo.r_gas * thermo.r_gas * it.tc * it.tc / it.pc)
			b:  comps.map(0.0778 * thermo.r_gas * it.tc / it.pc)
		}
		pm := thermo.by_roots(m)
		e := envelope.envelope(pm, s.z)!
		cricondenbar := e.cricondenbar or { panic('no cricondenbar') }
		cricondentherm := e.cricondentherm or { panic('no cricondentherm') }
		pc := s.critical[0][1]
		// worst distances: [side][far from the critical point, near it]
		mut worst := [[0.0, 0.0], [0.0, 0.0]]
		mut missed, mut unconverged, mut beyond := 0, 0, 0
		for side, line in [s.bubble, s.dew] {
			if s.system == 'natural gas' && side == 0 {
				// the failed trace: every T within 22–26 K
				assert line.all(it[0] > 22.0 && it[0] < 26.0)
				continue
			}
			for pt in line {
				if pt[1] > cricondenbar.p || pt[0] > cricondentherm.t {
					beyond++
					continue
				}
				if pt[1] < 1e-3 {
					unconverged++
					continue
				}
				gap := distance(pm, side, pt[0], pt[1], s.z) or {
					println('  missed: side ${side}, ${pt[0]} K, ${pt[1]} Pa')
					missed++
					continue
				}
				near := if pt[1] > 0.9 * pc { 1 } else { 0 }
				worst[side][near] = math.max(worst[side][near], gap)
			}
		}
		cs := envelope.critical_points(m, s.z)!
		mut dt, mut dp := math.inf(1), math.inf(1)
		for c in cs {
			for x in s.critical {
				if math.abs(c.t - x[0]) < dt {
					dt, dp = math.abs(c.t - x[0]), math.abs(c.p / x[1] - 1.0)
				}
			}
		}
		println('${s.system}: bubble ${s.bubble.len}, dew ${s.dew.len}; worst distance ${worst}; ${missed} missed, ${unconverged} below 1e-3 Pa, ${beyond} beyond the cricondenbar (${cricondenbar.p} Pa) or cricondentherm (${cricondentherm.t} K); critical |ΔT| ${dt:.3e} K, |ΔP|/P ${dp:.3e}')
		h := held[s.system] or { panic(s.system) }
		for side in 0 .. 2 {
			for near in 0 .. 2 {
				assert worst[side][near] <= h.worst[side][near], '${s.system} ${side} ${near}'
			}
		}
		assert missed == h.missed && unconverged == h.unconverged && beyond == h.beyond
		assert dt <= h.critical_t && dp <= h.critical_p
	}
}
