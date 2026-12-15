// Published data (M12 step 16): the new models against measured data
// (testdata/m12_published.json, from tools/gen_m12_published.py: ThermoML's
// sets and the papers' tables). Each deviation is recorded, a number that
// can't grow (below, `recorded`), and so is every point a model can't
// answer. PR is beside the new models where it can be, for scale. The
// measured envelopes are m12_envelopes_test.v's.
import components
import envelope
import flash
import json2
import math
import os
import thermo

struct PubLkpPoint {
	t         string @[json: 'T']
	x_methane string
	p_kpa     string @[json: 'P_kPa']
	y_other   string
}

struct PubLkpSet {
	system []string
	cas    []string
	doi    string
	points []PubLkpPoint
}

struct PubBinodalPoint {
	x_methanol string
	t          string @[json: 'T']
}

struct PubBinodal {
	cas    []string
	doi    string
	p_kpa  string @[json: 'P_kPa']
	points []PubBinodalPoint
}

struct PubInWaterPoint {
	t        string @[json: 'T']
	p_kpa    string @[json: 'P_kPa']
	x_hexane string
}

struct PubInWater {
	cas    []string
	doi    string
	points []PubInWaterPoint
}

struct PubTwPoint {
	t      string @[json: 'T']
	p3_mpa string @[json: 'P3_MPa']
	x_hc   string
	x_w    string
}

struct PubTwLine {
	a string
	b string
}

struct PubTsonopoulos {
	cas              []string
	three_phase_line PubTwLine
	points           []PubTwPoint
}

struct PubTieLine {
	t             string @[json: 'T']
	hexane_liquid map[string]string
	aqueous       map[string]string
}

struct PubTernary {
	cas       []string
	p_kpa     string @[json: 'P_kPa']
	tie_lines []PubTieLine
}

struct PubCpa {
	methanol_hexane_lle      PubBinodal
	hexane_in_water          PubInWater
	hexane_water_tsonopoulos PubTsonopoulos
	ternary                  PubTernary
}

struct PubPurePoint {
	t     string @[json: 'T']
	p_kpa string @[json: 'P_kPa']
	rho   string @[json: 'rho_kg_m3']
}

struct PubPureSet {
	compound string
	cas      string
	doi      string
	points   []PubPurePoint
}

struct PubPcsaftPure {
	psat    []PubPureSet
	density []PubPureSet
}

struct PubGasPoint {
	t     string @[json: 'T']
	x_gas string
	p_kpa string @[json: 'P_kPa']
}

struct PubGasSet {
	system []string
	cas    []string
	doi    string
	points []PubGasPoint
}

struct PubCritPoint {
	x      string
	tc     string @[json: 'Tc']
	pc_kpa string @[json: 'Pc_kPa']
}

struct PubCritSet {
	system []string
	cas    []string
	doi    string
	points []PubCritPoint
}

struct PubAzeotrope {
	system []string
	cas    []string
	p_kpa  string @[json: 'P_kPa']
	x1     string
	t      string @[json: 'T']
}

struct PubData {
	lkp_vle     []PubLkpSet
	cpa         PubCpa
	pcsaft_pure PubPcsaftPure
	psrk        []PubGasSet
	critical    []PubCritSet
	azeotropes  []PubAzeotrope
}

// M6's methanol–water sets at 101.3 kPa, for CPA
struct M6Point {
	x1 string
	t  string @[json: 'T']
	y1 string
}

struct M6PointTest {
	consistent bool
}

struct M6Set {
	system     []string
	cas        []string
	p_kpa      string @[json: 'P_kPa']
	points     []M6Point
	point_test M6PointTest
}

struct M6Data {
	vle []M6Set
}

const db = components.load_default() or { panic(err) }

fn data() !PubData {
	return json2.decode[PubData](os.read_file(os.join_path(@VMODROOT, 'testdata', 'm12_published.json'))!)!
}

// The deviations, recorded: each the measured value rounded up to two
// figures, so that a change that makes a model worse fails here.
const recorded = {
	'methane-ethane lkp mean |ΔP|/P':                      0.0092
	'methane-ethane lkp max |ΔP|/P':                       0.021
	'methane-ethane lkp missed':                           0.0
	'methane-ethane lkp mean |Δy|':                        0.017
	'methane-ethane lkp max |Δy|':                         0.029
	'methane-ethane pr mean |ΔP|/P':                       0.016
	'methane-ethane pr max |ΔP|/P':                        0.03
	'methane-ethane pr missed':                            0.0
	'methane-ethane pr mean |Δy|':                         0.0042
	'methane-ethane pr max |Δy|':                          0.0083
	'methane-propane lkp mean |ΔP|/P':                     0.016
	'methane-propane lkp max |ΔP|/P':                      0.041
	'methane-propane lkp missed':                          0.0
	'methane-propane lkp mean |Δy|':                       0.0095
	'methane-propane lkp max |Δy|':                        0.029
	'methane-propane pr mean |ΔP|/P':                      0.022
	'methane-propane pr max |ΔP|/P':                       0.037
	'methane-propane pr missed':                           0.0
	'methane-propane pr mean |Δy|':                        0.0029
	'methane-propane pr max |Δy|':                         0.013
	'methane-2-methylpropane lkp mean |ΔP|/P':             0.013
	'methane-2-methylpropane lkp max |ΔP|/P':              0.024
	'methane-2-methylpropane lkp missed':                  0.0
	'methane-2-methylpropane lkp mean |Δy|':               0.0059
	'methane-2-methylpropane lkp max |Δy|':                0.013
	'methane-2-methylpropane pr mean |ΔP|/P':              0.046
	'methane-2-methylpropane pr max |ΔP|/P':               0.058
	'methane-2-methylpropane pr missed':                   0.0
	'methane-2-methylpropane pr mean |Δy|':                0.0019
	'methane-2-methylpropane pr max |Δy|':                 0.0039
	'methane-butane lkp mean |ΔP|/P':                      0.017
	'methane-butane lkp max |ΔP|/P':                       0.094
	'methane-butane lkp missed':                           0.0
	'methane-butane lkp mean |Δy|':                        0.0033
	'methane-butane lkp max |Δy|':                         0.013
	'methane-butane pr mean |ΔP|/P':                       0.063
	'methane-butane pr max |ΔP|/P':                        0.11
	'methane-butane pr missed':                            0.0
	'methane-butane pr mean |Δy|':                         0.0036
	'methane-butane pr max |Δy|':                          0.015
	'methanol-hexane LLE cpa mean |Δx|':                   0.069
	'methanol-hexane LLE cpa max |Δx|':                    0.15
	'methanol-hexane LLE cpa missed':                      8.0
	'hexane in water (ThermoML) cpa mean |Δln x|':         0.37
	'hexane in water (ThermoML) cpa max |Δln x|':          0.68
	'hexane in water (ThermoML) cpa missed':               0.0
	'hexane in water (Tsonopoulos) cpa mean |Δln x|':      0.59
	'hexane in water (Tsonopoulos) cpa max |Δln x|':       0.92
	'hexane in water (Tsonopoulos) cpa missed':            0.0
	'water in hexane (Tsonopoulos) cpa mean |Δln x|':      0.22
	'water in hexane (Tsonopoulos) cpa max |Δln x|':       0.37
	'water in hexane (Tsonopoulos) cpa missed':            0.0
	'methanol-hexane-water LLE cpa mean |Δx methanol|':    0.0052
	'methanol-hexane-water LLE cpa max |Δx methanol|':     0.027
	'methanol-hexane-water LLE cpa missed':                0.0
	'methanol-water VLE cpa mean |ΔT|':                    0.7
	'methanol-water VLE cpa max |ΔT|':                     2.4
	'methanol-water VLE cpa missed':                       0.0
	'methanol-water VLE cpa mean |Δy|':                    0.014
	'methanol-water VLE cpa max |Δy|':                     0.055
	'ethane psat pcsaft mean |ΔP|/P %':                    0.49
	'ethane psat pcsaft max |ΔP|/P %':                     1.2
	'ethane psat pcsaft missed':                           0.0
	'propane psat pcsaft mean |ΔP|/P %':                   0.15
	'propane psat pcsaft max |ΔP|/P %':                    0.42
	'propane psat pcsaft missed':                          0.0
	'hexane psat pcsaft mean |ΔP|/P %':                    0.34
	'hexane psat pcsaft max |ΔP|/P %':                     1.2
	'hexane psat pcsaft missed':                           0.0
	'heptane psat pcsaft mean |ΔP|/P %':                   0.32
	'heptane psat pcsaft max |ΔP|/P %':                    3.5
	'heptane psat pcsaft missed':                          0.0
	'octane psat pcsaft mean |ΔP|/P %':                    0.39
	'octane psat pcsaft max |ΔP|/P %':                     0.61
	'octane psat pcsaft missed':                           0.0
	'decane psat pcsaft mean |ΔP|/P %':                    0.3
	'decane psat pcsaft max |ΔP|/P %':                     1.6
	'decane psat pcsaft missed':                           0.0
	'hexane liquid density pcsaft mean |Δρ|/ρ %':          0.48
	'hexane liquid density pcsaft max |Δρ|/ρ %':           0.91
	'hexane liquid density pcsaft missed':                 0.0
	'decane liquid density pcsaft mean |Δρ|/ρ %':          0.54
	'decane liquid density pcsaft max |Δρ|/ρ %':           1.1
	'decane liquid density pcsaft missed':                 0.0
	'carbon dioxide-methanol psrk mean |ΔP|/P':            0.045
	'carbon dioxide-methanol psrk max |ΔP|/P':             0.13
	'carbon dioxide-methanol psrk missed':                 0.0
	'methane-methanol psrk mean |ΔP|/P':                   0.12
	'methane-methanol psrk max |ΔP|/P':                    0.32
	'methane-methanol psrk missed':                        0.0
	'methanol-hexane critical pr mean |ΔT|':               9.5
	'methanol-hexane critical pr max |ΔT|':                18.0
	'methanol-hexane critical pr missed':                  0.0
	'methanol-hexane critical pr mean |ΔP|/P':             0.087
	'methanol-hexane critical pr max |ΔP|/P':              0.15
	'methanol-hexane critical pcsaft mean |ΔT|':           15.0
	'methanol-hexane critical pcsaft max |ΔT|':            21.0
	'methanol-hexane critical pcsaft missed':              0.0
	'methanol-hexane critical pcsaft mean |ΔP|/P':         0.16
	'methanol-hexane critical pcsaft max |ΔP|/P':          0.25
	'carbon dioxide-methanol critical pr mean |ΔT|':       7.2
	'carbon dioxide-methanol critical pr max |ΔT|':        14.0
	'carbon dioxide-methanol critical pr missed':          0.0
	'carbon dioxide-methanol critical pr mean |ΔP|/P':     0.037
	'carbon dioxide-methanol critical pr max |ΔP|/P':      0.12
	'carbon dioxide-methanol critical pcsaft mean |ΔT|':   17.0
	'carbon dioxide-methanol critical pcsaft max |ΔT|':    33.0
	'carbon dioxide-methanol critical pcsaft missed':      1.0
	'carbon dioxide-methanol critical pcsaft mean |ΔP|/P': 0.24
	'carbon dioxide-methanol critical pcsaft max |ΔP|/P':  0.44
	'carbon dioxide-hexane critical pr mean |ΔT|':         5.3
	'carbon dioxide-hexane critical pr max |ΔT|':          12.0
	'carbon dioxide-hexane critical pr missed':            0.0
	'carbon dioxide-hexane critical pr mean |ΔP|/P':       0.08
	'carbon dioxide-hexane critical pr max |ΔP|/P':        0.23
	'carbon dioxide-hexane critical pcsaft mean |ΔT|':     17.0
	'carbon dioxide-hexane critical pcsaft max |ΔT|':      34.0
	'carbon dioxide-hexane critical pcsaft missed':        0.0
	'carbon dioxide-hexane critical pcsaft mean |ΔP|/P':   0.13
	'carbon dioxide-hexane critical pcsaft max |ΔP|/P':    0.27
	'carbon dioxide-pentane critical pr mean |ΔT|':        3.6
	'carbon dioxide-pentane critical pr max |ΔT|':         8.6
	'carbon dioxide-pentane critical pr missed':           0.0
	'carbon dioxide-pentane critical pr mean |ΔP|/P':      0.055
	'carbon dioxide-pentane critical pr max |ΔP|/P':       0.09
	'carbon dioxide-pentane critical pcsaft mean |ΔT|':    18.0
	'carbon dioxide-pentane critical pcsaft max |ΔT|':     26.0
	'carbon dioxide-pentane critical pcsaft missed':       0.0
	'carbon dioxide-pentane critical pcsaft mean |ΔP|/P':  0.083
	'carbon dioxide-pentane critical pcsaft max |ΔP|/P':   0.27
	'carbon dioxide-heptane critical pr mean |ΔT|':        6.2
	'carbon dioxide-heptane critical pr max |ΔT|':         14.0
	'carbon dioxide-heptane critical pr missed':           0.0
	'carbon dioxide-heptane critical pr mean |ΔP|/P':      0.03
	'carbon dioxide-heptane critical pr max |ΔP|/P':       0.075
	'carbon dioxide-heptane critical pcsaft mean |ΔT|':    16.0
	'carbon dioxide-heptane critical pcsaft max |ΔT|':     32.0
	'carbon dioxide-heptane critical pcsaft missed':       0.0
	'carbon dioxide-heptane critical pcsaft mean |ΔP|/P':  0.073
	'carbon dioxide-heptane critical pcsaft max |ΔP|/P':   0.31
	'carbon dioxide-decane critical pr mean |ΔT|':         16.0
	'carbon dioxide-decane critical pr max |ΔT|':          84.0
	'carbon dioxide-decane critical pr missed':            0.0
	'carbon dioxide-decane critical pr mean |ΔP|/P':       3.3
	'carbon dioxide-decane critical pr max |ΔP|/P':        37.0
	'carbon dioxide-decane critical pcsaft mean |ΔT|':     20.0
	'carbon dioxide-decane critical pcsaft max |ΔT|':      70.0
	'carbon dioxide-decane critical pcsaft missed':        0.0
	'carbon dioxide-decane critical pcsaft mean |ΔP|/P':   0.11
	'carbon dioxide-decane critical pcsaft max |ΔP|/P':    0.46
	'methane-propane critical pr mean |ΔT|':               15.0
	'methane-propane critical pr max |ΔT|':                29.0
	'methane-propane critical pr missed':                  0.0
	'methane-propane critical pr mean |ΔP|/P':             0.025
	'methane-propane critical pr max |ΔP|/P':              0.046
	'methane-propane critical pcsaft mean |ΔT|':           16.0
	'methane-propane critical pcsaft max |ΔT|':            31.0
	'methane-propane critical pcsaft missed':              0.0
	'methane-propane critical pcsaft mean |ΔP|/P':         0.018
	'methane-propane critical pcsaft max |ΔP|/P':          0.029
	'methane-decane critical pr mean |ΔT|':                27.0
	'methane-decane critical pr max |ΔT|':                 27.0
	'methane-decane critical pr missed':                   0.0
	'methane-decane critical pr mean |ΔP|/P':              0.15
	'methane-decane critical pr max |ΔP|/P':               0.15
	'methane-decane critical pcsaft mean |ΔT|':            30.0
	'methane-decane critical pcsaft max |ΔT|':             30.0
	'methane-decane critical pcsaft missed':               0.0
	'methane-decane critical pcsaft mean |ΔP|/P':          0.027
	'methane-decane critical pcsaft max |ΔP|/P':           0.027
	'ethanol-water azeotrope nrtl |ΔT|':                   0.21
	'ethanol-water azeotrope nrtl |Δx|':                   0.023
	'ethanol-water azeotrope unifac_dortmund |ΔT|':        0.28
	'ethanol-water azeotrope unifac_dortmund |Δx|':        0.0052
	'ethanol-water azeotrope psrk |ΔT|':                   0.027
	'ethanol-water azeotrope psrk |Δx|':                   0.037
	'acetone-chloroform azeotrope nrtl |ΔT|':              0.17
	'acetone-chloroform azeotrope nrtl |Δx|':              0.017
	'acetone-chloroform azeotrope unifac_dortmund |ΔT|':   0.45
	'acetone-chloroform azeotrope unifac_dortmund |Δx|':   0.0024
	'acetone-chloroform azeotrope psrk |ΔT|':              0.78
	'acetone-chloroform azeotrope psrk |Δx|':              0.0063
	'chloroform-methanol azeotrope nrtl |ΔT|':             0.0098
	'chloroform-methanol azeotrope nrtl |Δx|':             0.011
	'chloroform-methanol azeotrope unifac_dortmund |ΔT|':  0.19
	'chloroform-methanol azeotrope unifac_dortmund |Δx|':  0.005
	'chloroform-methanol azeotrope psrk |ΔT|':             0.83
	'chloroform-methanol azeotrope psrk |Δx|':             0.017
	'methanol-acetone azeotrope nrtl |ΔT|':                0.14
	'methanol-acetone azeotrope nrtl |Δx|':                0.016
	'methanol-acetone azeotrope unifac_dortmund |ΔT|':     0.11
	'methanol-acetone azeotrope unifac_dortmund |Δx|':     0.013
	'methanol-acetone azeotrope psrk |ΔT|':                0.038
	'methanol-acetone azeotrope psrk |Δx|':                0.025
}

// within asserts a deviation is no larger than recorded, and prints it.
fn within(key string, value f64) {
	println('${key}: ${value:.3e}')
	bound := recorded[key] or {
		assert false, '${key} is not recorded'
		return
	}
	assert value <= bound, '${key}: ${value} against ${bound} recorded'
}

// Stats gathers absolute deviations, and the points with no answer.
struct Stats {
mut:
	sum    f64
	worst  f64
	n      int
	missed int
}

fn (mut s Stats) add(d f64) {
	s.sum += math.abs(d)
	s.worst = math.max(s.worst, math.abs(d))
	s.n++
}

fn (s Stats) mean() f64 {
	return if s.n == 0 { 0.0 } else { s.sum / f64(s.n) }
}

// report records a Stats under key: its mean and worst, and its misses.
fn (s Stats) report(key string, what string) {
	within('${key} mean ${what}', s.mean())
	within('${key} max ${what}', s.worst)
	within('${key} missed', f64(s.missed))
}

fn pr_of(cas []string) !thermo.Fluid {
	return db.fluid(.pr, cas, components.FluidOptions{})!
}

fn vapour_of(r flash.FlashResult) []f64 {
	for ph in r.phases {
		if ph.label == .vapor {
			return ph.state.n
		}
	}
	return []f64{}
}

// Criterion 1: May et al.'s methane binaries on LKP (PR beside): each
// point's bubble P at the measured T and x, started at the measured P, and
// its vapour.
fn test_lkp_vle_against_the_data() {
	sets := data()!.lkp_vle
	assert sets.len == 4
	for s in sets {
		for name in ['lkp', 'pr'] {
			model := if name == 'lkp' { db.lkp(s.cas)!.fluid.model } else { pr_of(s.cas)!.model }
			mut dp, mut dy := Stats{}, Stats{}
			for pt in s.points {
				x := pt.x_methane.f64()
				p := pt.p_kpa.f64() * 1e3
				r := flash.bubble_p(model, pt.t.f64(), [x, 1.0 - x], estimate: p) or {
					dp.missed++
					continue
				}
				dp.add(r.p / p - 1.0)
				y := vapour_of(r)
				dy.add(y[1] - pt.y_other.f64())
			}
			dp.report('${s.system.join('-')} ${name}', '|ΔP|/P')
			within('${s.system.join('-')} ${name} mean |Δy|', dy.mean())
			within('${s.system.join('-')} ${name} max |Δy|', dy.worst)
		}
	}
}

// two_liquids is a PT flash's two liquids, the first the lighter, or none.
fn two_liquids(model thermo.PhaseModel, t f64, p f64, z []f64) ?([]f64, []f64) {
	r := flash.pt(model, t, p, z) or { return none }
	if r.phases.len != 2 || r.phases.any(it.label == .vapor) {
		return none
	}
	return r.phases[0].state.n, r.phases[1].state.n
}

// Criterion 3, methanol–hexane's binodal at 100 kPa: at each measured T a
// PT flash of an equimolar feed, the measured liquid against the model's
// nearer liquid. Above the model's upper critical solution T there's no
// split, a miss.
fn test_cpa_methanol_hexane_lle() {
	b := data()!.cpa.methanol_hexane_lle
	model := db.cpa(b.cas)!.fluid.model
	p := b.p_kpa.f64() * 1e3
	mut dx := Stats{}
	for pt in b.points {
		light, heavy := two_liquids(model, pt.t.f64(), p, [0.5, 0.5]) or {
			dx.missed++
			continue
		}
		x := pt.x_methanol.f64()
		dx.add(math.min(math.abs(light[0] - x), math.abs(heavy[0] - x)))
	}
	dx.report('methanol-hexane LLE cpa', '|Δx|')
}

// Criterion 3, n-hexane and water's mutual solubilities: a PT flash of an
// equimolar feed, each liquid's minor compound against the data's, in
// ln x (they span four decades). Tsonopoulos and Wilson's states are
// taken at 1.5 times their three-phase line's P, two liquids there.
// CPA's water–hexane kᵢⱼ is 0, as in Kontogeorgis et al.'s Part 2.
fn test_cpa_hexane_water_solubilities() {
	d := data()!.cpa
	mut model := db.cpa(d.hexane_in_water.cas)!.fluid.model
	mut in_water := Stats{}
	for pt in d.hexane_in_water.points {
		light, heavy := two_liquids(model, pt.t.f64(), pt.p_kpa.f64() * 1e3, [0.5, 0.5]) or {
			in_water.missed++
			continue
		}
		_ = light
		in_water.add(math.log(heavy[0] / pt.x_hexane.f64()))
	}
	in_water.report('hexane in water (ThermoML) cpa', '|Δln x|')
	tw := d.hexane_water_tsonopoulos
	model = db.cpa(tw.cas)!.fluid.model
	a, bb := tw.three_phase_line.a.f64(), tw.three_phase_line.b.f64()
	mut hc, mut w := Stats{}, Stats{}
	for pt in tw.points {
		t := pt.t.f64()
		p := 1.5 * math.exp(a - bb / t) * 1e6
		light, heavy := two_liquids(model, t, p, [0.5, 0.5]) or {
			hc.missed++
			continue
		}
		if pt.x_hc != '' {
			hc.add(math.log(heavy[0] / pt.x_hc.f64()))
		}
		if pt.x_w != '' {
			w.add(math.log(light[1] / pt.x_w.f64()))
		}
	}
	hc.report('hexane in water (Tsonopoulos) cpa', '|Δln x|')
	w.report('water in hexane (Tsonopoulos) cpa', '|Δln x|')
}

// Criterion 3, methanol + hexane + water's tie lines at 101.3 kPa: a PT
// flash of each tie line's mean, each liquid's methanol against the data's.
fn test_cpa_ternary_lle() {
	tern := data()!.cpa.ternary
	model := db.cpa(tern.cas)!.fluid.model // methanol, hexane, water
	p := tern.p_kpa.f64() * 1e3
	mut dx := Stats{}
	for line in tern.tie_lines {
		h := line.hexane_liquid
		aq := line.aqueous
		hm, hw := h['methanol'].f64(), h['water'].f64()
		am, ah := aq['methanol'].f64(), aq['hexane'].f64()
		hexane_liquid := [hm, 1.0 - hm - hw, hw]
		aqueous := [am, ah, 1.0 - am - ah]
		mut feed := []f64{len: 3}
		for i in 0 .. 3 {
			feed[i] = (hexane_liquid[i] + aqueous[i]) / 2.0
		}
		light, heavy := two_liquids(model, line.t.f64(), p, feed) or {
			dx.missed++
			continue
		}
		dx.add(light[0] - hm)
		dx.add(heavy[0] - am)
	}
	dx.report('methanol-hexane-water LLE cpa', '|Δx methanol|')
}

// Criterion 3, water–methanol's VLE at 101.3 kPa: M6's consistent sets,
// each point's bubble T on CPA and its vapour.
fn test_cpa_water_methanol_vle() {
	m6 := json2.decode[M6Data](os.read_file(os.join_path(@VMODROOT, 'testdata', 'm6_published.json'))!)!
	sets := m6.vle.filter(it.system[0] == 'methanol' && it.point_test.consistent)
	assert sets.len == 4
	model := db.cpa(sets[0].cas)!.fluid.model
	mut dt, mut dy := Stats{}, Stats{}
	for s in sets {
		p := s.p_kpa.f64() * 1e3
		for pt in s.points {
			x1 := pt.x1.f64()
			r := flash.bubble_t(model, p, [x1, 1.0 - x1], estimate: pt.t.f64()) or {
				dt.missed++
				continue
			}
			dt.add(r.t - pt.t.f64())
			dy.add(vapour_of(r)[0] - pt.y1.f64())
		}
	}
	dt.report('methanol-water VLE cpa', '|ΔT|')
	within('methanol-water VLE cpa mean |Δy|', dy.mean())
	within('methanol-water VLE cpa max |Δy|', dy.worst)
}

// Criterion 4, PC-SAFT's pure compounds: Psat on its own saturation line,
// and the liquid's density by a PT flash, each against ThermoML's, in
// relative AAD (%) as Gross and Sadowski report theirs.
fn test_pcsaft_pure_compounds() {
	d := data()!.pcsaft_pure
	for s in d.psat {
		setup := db.pcsaft([s.cas])!
		m := setup.fluid.helmholtz()!
		mut dp := Stats{}
		for pt in s.points {
			sat := envelope.saturation_pressure(m, pt.t.f64()) or {
				dp.missed++
				continue
			}
			dp.add(100.0 * (sat.p / (pt.p_kpa.f64() * 1e3) - 1.0))
		}
		dp.report('${s.compound} psat pcsaft', '|ΔP|/P %')
	}
	for s in d.density {
		setup := db.pcsaft([s.cas])!
		mw := db.find(s.cas)!.component()!.mw
		mut dr := Stats{}
		for pt in s.points {
			r := flash.pt(setup.fluid.model, pt.t.f64(), pt.p_kpa.f64() * 1e3, [1.0]) or {
				dr.missed++
				continue
			}
			if r.phases.len != 1 || r.phases[0].label == .vapor {
				dr.missed++
				continue
			}
			rho := mw / r.phases[0].state.molar_volume()
			dr.add(100.0 * (rho / pt.rho.f64() - 1.0))
		}
		dr.report('${s.compound} liquid density pcsaft', '|Δρ|/ρ %')
	}
}

// Criterion 5, PSRK's gases in methanol: each point's bubble P at the
// measured T and x, started at the measured P.
fn test_psrk_gases_in_methanol() {
	for s in data()!.psrk {
		model := db.psrk(s.cas)!.fluid.model
		mut dp := Stats{}
		for pt in s.points {
			x := pt.x_gas.f64()
			p := pt.p_kpa.f64() * 1e3
			r := flash.bubble_p(model, pt.t.f64(), [x, 1.0 - x], estimate: p) or {
				dp.missed++
				continue
			}
			dp.add(r.p / p - 1.0)
		}
		dp.report('${s.system.join('-')} psrk', '|ΔP|/P')
	}
}

// critical_gap is how far a critical point is from a measured (T, P), in
// T/Tc and ln P together.
fn critical_gap(c envelope.Critical, tc f64, pc f64) f64 {
	return math.hypot(c.t / tc - 1.0, math.log(c.p / pc))
}

// Criterion 7, binary critical points on PR and PC-SAFT: each measured
// composition's critical points by Heidemann and Khalil (D13), the one
// nearest the measured (T, ln P) against it. The largest gaps are the
// models': PR on CO₂–n-decane with ChemSep's kᵢⱼ 0.114 has a type III
// curve (ThermoC's crit2 traces the same, from decane to 360 MPa by x₁
// 0.65: envelope/thermoc_test.v), so near x₁ 0.9 the measured liquid–
// vapour critical points (345–385 K, 12–17 MPa) have none nearby, only
// the liquid–liquid branch's at 302 K and 38 MPa or 377 K and 470 MPa;
// and PC-SAFT with no kᵢⱼ puts CO₂–methanol's at 0.912 33 K low.
fn test_critical_points_against_the_data() {
	for s in data()!.critical {
		for name in ['pr', 'pcsaft'] {
			m := if name == 'pr' {
				pr_of(s.cas)!.helmholtz()!
			} else {
				db.pcsaft(s.cas)!.fluid.helmholtz()!
			}
			mut dt, mut dp := Stats{}, Stats{}
			for pt in s.points {
				x := pt.x.f64()
				if x <= 0.0 || x >= 1.0 {
					continue
				}
				cs := envelope.critical_points(m, [x, 1.0 - x]) or {
					dt.missed++
					continue
				}
				if cs.len == 0 {
					dt.missed++
					continue
				}
				tc := pt.tc.f64()
				pc := pt.pc_kpa.f64() * 1e3
				// the nearest in T and ln P together: a curve can pass the
				// measured T again on another branch (CO₂–n-decane's
				// liquid–liquid one, at tens of times the P)
				mut best := cs[0]
				for c in cs {
					if critical_gap(c, tc, pc) < critical_gap(best, tc, pc) {
						best = c
					}
				}
				if math.abs(math.log(best.p / pc)) > 0.5 {
					println('  ${s.system.join('-')} ${name} x ${x}: measured ${tc} K ${pc} Pa; nearest ${best.t} K ${best.p} Pa of ${cs.map('${it.t:.1f} K ${it.p:.3e}')}')
				}
				dt.add(best.t - tc)
				dp.add(best.p / (pt.pc_kpa.f64() * 1e3) - 1.0)
			}
			key := '${s.system.join('-')} critical ${name}'
			dt.report(key, '|ΔT|')
			within('${key} mean |ΔP|/P', dp.mean())
			within('${key} max |ΔP|/P', dp.worst)
		}
	}
}

// Criterion 9, azeotropes at their measured P on NRTL, UNIFAC (Dortmund)
// and PSRK: azeotrope_t from the measured x, its T and x against the data.
// A model without the pair (NRTL's bank) is refused, recorded.
fn test_azeotropes_against_the_data() {
	for a in data()!.azeotropes {
		p := a.p_kpa.f64() * 1e3
		x1 := a.x1.f64()
		for name in ['nrtl', 'unifac_dortmund', 'psrk'] {
			key := '${a.system.join('-')} azeotrope ${name}'
			model := match name {
				'nrtl' {
					db.gamma_phi(a.cas, liquid: .nrtl) or {
						println('${key}: ${err.msg()}')
						within('${key} refused', 1.0)
						continue
					}.fluid.model
				}
				'unifac_dortmund' {
					db.gamma_phi(a.cas, liquid: .unifac_dortmund)!.fluid.model
				}
				else {
					db.psrk(a.cas)!.fluid.model
				}
			}
			r := flash.azeotrope_t(model, p, [x1, 1.0 - x1], flash.VfParams{}) or {
				println('${key}: ${err.msg()}')
				within('${key} missed', 1.0)
				continue
			}
			within('${key} |ΔT|', math.abs(r.t - a.t.f64()))
			within('${key} |Δx|', math.abs(r.phases[0].state.n[0] - x1))
		}
	}
}
