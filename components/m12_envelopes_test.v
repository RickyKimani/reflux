// Measured envelopes (M12 step 16, criterion 8): Gonzalez and Lee's natural
// gases, Avila et al.'s, and ThermoML's methane–ethane–n-pentane sets
// (testdata/m12_published.json, from tools/gen_m12_published.py), on PR,
// LKP and PC-SAFT. Each envelope is traced once, as `reflux envelope` does
// but without each point's stability test (a point inside a third phase's
// region is still the two phases' line), from below the lowest measured
// P; each measured dew or bubble point is read off the traced line on its
// side, the T at its P nearest its own (linear in ln P between the line's
// points, which lie 0.05 to 0.1 apart in ln T and ln P). Each deviation is
// recorded, a number that can't grow, and so is every point the line
// doesn't reach (above its cricondenbar, or the trace ended short) and
// every envelope a model can't start. Measured, under tcc, 3.6 minutes.
//
// What the numbers say (step 16's write-up has the rest):
// - Gonzalez and Lee's samples 6 and 10 (2.30% and 0.27% n-hexane, as
//   their Table II prints them) have dew points at low P up to 58–70 K
//   below all three models, which agree with each other there to a few K:
//   the gap is the data's or the analysis', not one model's.
// - LKP's envelope doesn't start for Avila et al.'s gases 1 and 2: its dew
//   point at 1 bar, a trace of n-octane's at Tr about 0.4, stops at a local
//   minimum of |F| (carried forward); every point of those two is a miss.
// - Several traces on Avila et al.'s eleven-component gases end short of
//   their start's P again, Newton stopping at |F| 1e-8 against the
//   trace's 1e-11 or a corrector failing (carried forward): the points past
//   the end are misses.
import components
import envelope
import json2
import math
import os

struct EnvCompound {
	name   string
	cas    string
	amount string
}

struct EnvPoint {
	t string @[json: 'T']
	p string @[json: 'P']
}

struct EnvUnits {
	t string @[json: 'T']
	p string @[json: 'P']
}

struct EnvSet {
	name      string
	compounds []EnvCompound
	basis     string
	units     EnvUnits
	dew       []EnvPoint
	bubble    []EnvPoint
}

struct EnvData {
	envelopes []EnvSet
}

const db = components.load_default() or { panic(err) }

// psia, exactly: lbf/in² in Pa
const psia = 0.45359237 * 9.80665 / (0.0254 * 0.0254)

// The deviations, recorded: each the measured value rounded up to two
// figures, so that a change that makes a model worse fails here.
const recorded = {
	'methane + ethane + pentane (10.1016/j.fluid.2005.11.010) pr mean |ΔT|':     4.5
	'methane + ethane + pentane (10.1016/j.fluid.2005.11.010) pr max |ΔT|':      16.0
	'methane + ethane + pentane (10.1016/j.fluid.2005.11.010) pr missed':        1.0
	'methane + ethane + pentane (10.1016/j.fluid.2005.11.010) lkp mean |ΔT|':    1.7
	'methane + ethane + pentane (10.1016/j.fluid.2005.11.010) lkp max |ΔT|':     4.5
	'methane + ethane + pentane (10.1016/j.fluid.2005.11.010) lkp missed':       0.0
	'methane + ethane + pentane (10.1016/j.fluid.2005.11.010) pcsaft mean |ΔT|': 3.3
	'methane + ethane + pentane (10.1016/j.fluid.2005.11.010) pcsaft max |ΔT|':  15.0
	'methane + ethane + pentane (10.1016/j.fluid.2005.11.010) pcsaft missed':    1.0
	'methane + ethane + pentane (10.1021/acs.jced.8b00706) pr mean |ΔT|':        6.2
	'methane + ethane + pentane (10.1021/acs.jced.8b00706) pr max |ΔT|':         8.3
	'methane + ethane + pentane (10.1021/acs.jced.8b00706) pr missed':           0.0
	'methane + ethane + pentane (10.1021/acs.jced.8b00706) lkp mean |ΔT|':       11.0
	'methane + ethane + pentane (10.1021/acs.jced.8b00706) lkp max |ΔT|':        11.0
	'methane + ethane + pentane (10.1021/acs.jced.8b00706) lkp missed':          0.0
	'methane + ethane + pentane (10.1021/acs.jced.8b00706) pcsaft mean |ΔT|':    7.6
	'methane + ethane + pentane (10.1021/acs.jced.8b00706) pcsaft max |ΔT|':     9.3
	'methane + ethane + pentane (10.1021/acs.jced.8b00706) pcsaft missed':       0.0
	"Gonzalez and Lee's sample 5 pr mean |ΔT|":                                  2.8
	"Gonzalez and Lee's sample 5 pr max |ΔT|":                                   6.9
	"Gonzalez and Lee's sample 5 pr missed":                                     1.0
	"Gonzalez and Lee's sample 5 lkp mean |ΔT|":                                 3.4
	"Gonzalez and Lee's sample 5 lkp max |ΔT|":                                  7.4
	"Gonzalez and Lee's sample 5 lkp missed":                                    0.0
	"Gonzalez and Lee's sample 5 pcsaft mean |ΔT|":                              3.3
	"Gonzalez and Lee's sample 5 pcsaft max |ΔT|":                               7.2
	"Gonzalez and Lee's sample 5 pcsaft missed":                                 1.0
	"Gonzalez and Lee's sample 6 pr mean |ΔT|":                                  29.0
	"Gonzalez and Lee's sample 6 pr max |ΔT|":                                   59.0
	"Gonzalez and Lee's sample 6 pr missed":                                     0.0
	"Gonzalez and Lee's sample 6 lkp mean |ΔT|":                                 32.0
	"Gonzalez and Lee's sample 6 lkp max |ΔT|":                                  60.0
	"Gonzalez and Lee's sample 6 lkp missed":                                    0.0
	"Gonzalez and Lee's sample 6 pcsaft mean |ΔT|":                              30.0
	"Gonzalez and Lee's sample 6 pcsaft max |ΔT|":                               60.0
	"Gonzalez and Lee's sample 6 pcsaft missed":                                 0.0
	"Gonzalez and Lee's sample 10 pr mean |ΔT|":                                 19.0
	"Gonzalez and Lee's sample 10 pr max |ΔT|":                                  58.0
	"Gonzalez and Lee's sample 10 pr missed":                                    0.0
	"Gonzalez and Lee's sample 10 lkp mean |ΔT|":                                29.0
	"Gonzalez and Lee's sample 10 lkp max |ΔT|":                                 70.0
	"Gonzalez and Lee's sample 10 lkp missed":                                   0.0
	"Gonzalez and Lee's sample 10 pcsaft mean |ΔT|":                             23.0
	"Gonzalez and Lee's sample 10 pcsaft max |ΔT|":                              67.0
	"Gonzalez and Lee's sample 10 pcsaft missed":                                0.0
	"Avila et al.'s gas 1 pr mean |ΔT|":                                         2.2
	"Avila et al.'s gas 1 pr max |ΔT|":                                          4.2
	"Avila et al.'s gas 1 pr missed":                                            4.0
	"Avila et al.'s gas 1 lkp missed":                                           18.0
	"Avila et al.'s gas 1 pcsaft mean |ΔT|":                                     0.6
	"Avila et al.'s gas 1 pcsaft max |ΔT|":                                      0.94
	"Avila et al.'s gas 1 pcsaft missed":                                        1.0
	"Avila et al.'s gas 2 pr mean |ΔT|":                                         2.5
	"Avila et al.'s gas 2 pr max |ΔT|":                                          5.6
	"Avila et al.'s gas 2 pr missed":                                            4.0
	"Avila et al.'s gas 2 lkp missed":                                           17.0
	"Avila et al.'s gas 2 pcsaft mean |ΔT|":                                     1.2
	"Avila et al.'s gas 2 pcsaft max |ΔT|":                                      3.0
	"Avila et al.'s gas 2 pcsaft missed":                                        4.0
	"Avila et al.'s gas 3 pr mean |ΔT|":                                         2.2
	"Avila et al.'s gas 3 pr max |ΔT|":                                          4.4
	"Avila et al.'s gas 3 pr missed":                                            2.0
	"Avila et al.'s gas 3 lkp mean |ΔT|":                                        2.8
	"Avila et al.'s gas 3 lkp max |ΔT|":                                         9.1
	"Avila et al.'s gas 3 lkp missed":                                           0.0
	"Avila et al.'s gas 3 pcsaft mean |ΔT|":                                     0.79
	"Avila et al.'s gas 3 pcsaft max |ΔT|":                                      2.2
	"Avila et al.'s gas 3 pcsaft missed":                                        0.0
	"Avila et al.'s gas 4 pr mean |ΔT|":                                         5.2
	"Avila et al.'s gas 4 pr max |ΔT|":                                          20.0
	"Avila et al.'s gas 4 pr missed":                                            9.0
	"Avila et al.'s gas 4 lkp mean |ΔT|":                                        2.7
	"Avila et al.'s gas 4 lkp max |ΔT|":                                         9.2
	"Avila et al.'s gas 4 lkp missed":                                           7.0
	"Avila et al.'s gas 4 pcsaft mean |ΔT|":                                     3.6
	"Avila et al.'s gas 4 pcsaft max |ΔT|":                                      18.0
	"Avila et al.'s gas 4 pcsaft missed":                                        9.0
	"Avila et al.'s gas 5 pr mean |ΔT|":                                         3.3
	"Avila et al.'s gas 5 pr max |ΔT|":                                          8.2
	"Avila et al.'s gas 5 pr missed":                                            5.0
	"Avila et al.'s gas 5 lkp mean |ΔT|":                                        3.5
	"Avila et al.'s gas 5 lkp max |ΔT|":                                         53.0
	"Avila et al.'s gas 5 lkp missed":                                           0.0
	"Avila et al.'s gas 5 pcsaft mean |ΔT|":                                     1.1
	"Avila et al.'s gas 5 pcsaft max |ΔT|":                                      4.9
	"Avila et al.'s gas 5 pcsaft missed":                                        5.0
	'envelopes refused':                                                         2.0
}

fn within(key string, value f64) {
	println('${key}: ${value:.3e}')
	bound := recorded[key] or {
		assert false, '${key} is not recorded'
		return
	}
	assert value <= bound, '${key}: ${value} against ${bound} recorded'
}

// in_si is a measured point's T in K and P in Pa; a 'c' after a number
// marks the paper's critical point, read as the number.
fn in_si(pt EnvPoint, u EnvUnits) (f64, f64) {
	mut t := pt.t.trim_right('c').f64()
	if u.t == 'degF' {
		t = (t + 459.67) * 5.0 / 9.0
	}
	p := pt.p.trim_right('c').f64() * match u.p {
		'psia' { psia }
		'kPa' { 1e3 }
		'1e5 Pa' { 1e5 }
		else { panic('unit ${u.p}') }
	}
	return t, p
}

// feed is a set's composition as mole fractions, normalised, "the rest"
// the remainder.
fn feed(s EnvSet) []f64 {
	scale := if s.basis == 'mole %' { 100.0 } else { 1.0 }
	mut z := []f64{}
	mut sum := 0.0
	mut rest := -1
	for i, c in s.compounds {
		if c.amount == 'the rest' {
			rest = i
			z << 0.0
			continue
		}
		z << c.amount.f64() / scale
		sum += z[i]
	}
	if rest >= 0 {
		z[rest] = 1.0 - sum
		sum = 1.0
	}
	return z.map(it / sum)
}

// dew_side says an envelope point is on the dew line: there the vapour is
// the feed, and the liquid the incipient phase.
fn dew_side(pt envelope.EnvelopePoint, z []f64) bool {
	mut dv, mut dl := 0.0, 0.0
	for i in 0 .. z.len {
		dv += math.abs(pt.vapour[i] - z[i])
		dl += math.abs(pt.liquid[i] - z[i])
	}
	return dv < dl
}

// line_t is the T at P on the traced line's side nearest t, linear in
// ln P between consecutive points of that side: none where no segment of
// it spans P.
fn line_t(e envelope.Envelope, dew bool, z []f64, t f64, p f64) ?f64 {
	mut best := math.inf(1)
	lp := math.log(p)
	for i in 1 .. e.points.len {
		a, b := e.points[i - 1], e.points[i]
		if dew_side(a, z) != dew || dew_side(b, z) != dew {
			continue
		}
		la, lb := math.log(a.p), math.log(b.p)
		if (lp - la) * (lp - lb) > 0.0 || la == lb {
			continue
		}
		tt := a.t + (b.t - a.t) * (lp - la) / (lb - la)
		if math.abs(tt - t) < math.abs(best - t) {
			best = tt
		}
	}
	if best == math.inf(1) {
		return none
	}
	return best
}

fn test_envelopes_against_the_data() {
	sets := json2.decode[EnvData](os.read_file(os.join_path(@VMODROOT, 'testdata',
		'm12_published.json'))!)!.envelopes
	mut refused := 0
	for s in sets {
		z := feed(s)
		cas := s.compounds.map(it.cas)
		mut p_low := 1e5
		for pt in s.dew {
			_, p := in_si(pt, s.units)
			p_low = math.min(p_low, 0.9 * p)
		}
		for pt in s.bubble {
			_, p := in_si(pt, s.units)
			p_low = math.min(p_low, 0.9 * p)
		}
		for name in ['pr', 'lkp', 'pcsaft'] {
			model := match name {
				'pr' { db.fluid(.pr, cas, components.FluidOptions{})!.model }
				'lkp' { db.lkp(cas)!.fluid.model }
				else { db.pcsaft(cas)!.fluid.model }
			}
			key := '${s.name} ${name}'
			e := envelope.envelope(model, z, p_start: p_low, stability: false) or {
				println('${key}: no envelope: ${err.msg()}')
				refused++
				within('${key} missed', f64(s.dew.len + s.bubble.len))
				continue
			}
			mut sum, mut worst := 0.0, 0.0
			mut n, mut missed := 0, 0
			for dew, points in [s.bubble, s.dew] {
				for pt in points {
					t, p := in_si(pt, s.units)
					lt := line_t(e, dew == 1, z, t, p) or {
						missed++
						continue
					}
					sum += math.abs(lt - t)
					worst = math.max(worst, math.abs(lt - t))
					n++
				}
			}
			within('${key} mean |ΔT|', if n == 0 { 0.0 } else { sum / f64(n) })
			within('${key} max |ΔT|', worst)
			within('${key} missed', f64(missed))
			if !e.complete {
				println('${key}: the trace ended short: ${e.ended}')
			}
		}
	}
	within('envelopes refused', f64(refused))
}
