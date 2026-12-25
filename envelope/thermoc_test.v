// Binary critical curves against ThermoC's crit2 (M12 step 16, criterion 7
// as amended in step 9), on PR (ThermoC's mixing theory 1FS, reflux's vdW1
// on each aᵢ(T); its 1F is a one-fluid corresponding-states theory, another
// model) and PC-SAFT (1FGS), each model on the
// same constants: tools/gen_m12_thermoc.py writes ThermoC's parameter files
// from reflux's own data and runs crit2 as DWSIM 9.0.5 ships it. crit2 is
// an independent code: Heidemann and Khalil's conditions (or its own) on
// its own equations, traced by its own method.
//
// crit2 prints x₁, V, T and P to four decimals, so each of its points is
// judged against what its rounding allows: reflux's critical point at the
// printed x₁ (the one nearest in T and ln P) within |dT/dx₁|·5e-5 + 5e-5 K
// of the printed T, and likewise in P (MPa), the slopes from crit2's own
// neighbouring points. What lies beyond that is recorded as a number that
// can't grow.
import envelope
import eos
import math
import os
import thermo
import x.json2

const fixture = os.join_path(@VMODROOT, 'testdata', 'm12_thermoc.json')

// half crit2's last printed digit
const half_digit = 5e-5

fn load() ![]json2.Any {
	return json2.decode[json2.Any](os.read_file(fixture)!)!.as_map()['systems']!.as_array()
}

fn component(c map[string]json2.Any, name string) !thermo.Component {
	return thermo.Component{
		name:  name
		tc:    c['tc']!.f64()
		pc:    c['pc']!.f64()
		omega: c['omega']!.f64()
		mw:    c['mw']!.f64()
	}
}

fn model_of(s map[string]json2.Any) !thermo.Model {
	names := s['system']!.as_array().map(it.str())
	consts := s['constants']!.as_array().map(it.as_map())
	if s['model']!.str() == 'PR' {
		k := s['kij']!.f64()
		comps := [component(consts[0], names[0])!, component(consts[1], names[1])!]
		return thermo.new_cubic(.pr, comps, kij: [0.0, k, k, 0.0])!
	}
	mut comps := []eos.PcSaftComponent{}
	for i, r in s['parameters']!.as_array().map(it.as_map()) {
		comps << eos.PcSaftComponent{
			comp:  component(consts[i], names[i])!
			m:     r['m']!.f64()
			sigma: r['sigma']!.f64()
			eps:   r['epsilon_k']!.f64()
		}
	}
	return eos.pcsaft(comps, [], [])!
}

fn critical_gap(c envelope.Critical, t f64, p f64) f64 {
	return math.hypot(c.t / t - 1.0, math.log(c.p / p))
}

// slope is |dy/dx₁| along a printed curve at point i, from its neighbours.
fn slope(curve [][]f64, i int, k int) f64 {
	a := if i > 0 { i - 1 } else { i }
	b := if i + 1 < curve.len { i + 1 } else { i }
	if b == a || curve[b][0] == curve[a][0] {
		return 0.0
	}
	return math.abs((curve[b][k] - curve[a][k]) / (curve[b][0] - curve[a][0]))
}

// model_slope is |dT/dx₁| (K) and |dP/dx₁| (MPa) along the model's own
// critical curve through c, by central differences at x₁ ± 1e-4, each side's
// point the one nearest c.
fn model_slope(m thermo.Model, x1 f64, c envelope.Critical) !(f64, f64) {
	h := 1e-4
	mut ends := []envelope.Critical{}
	for x in [x1 - h, x1 + h] {
		cs := envelope.critical_points(m, [x, 1.0 - x])!
		if cs.len == 0 {
			return error('no critical point at x₁ ${x}')
		}
		mut best := cs[0]
		for q in cs {
			if critical_gap(q, c.t, c.p) < critical_gap(best, c.t, c.p) {
				best = q
			}
		}
		ends << best
	}
	return math.abs(ends[1].t - ends[0].t) / (2.0 * h), math.abs(ends[1].p - ends[0].p) / (2e6 * h)
}

struct Tally {
mut:
	points int
	beyond int // beyond crit2's rounding in T or P
	missed int // no critical point of reflux's near crit2's
	worst  f64 // the largest gap in units of what rounding allows
}

// recorded is each system's tally, as measured: numbers that can't grow.
// Every point crit2 prints is reflux's within its rounding but two, on
// CO₂–n-decane's PR: crit2's curve 2 there holds T at 292.8562 K over five
// x₁ (0.1332 to 0.168) as P climbs, and at its points reflux's B̃ has
// λ₁ 0.88 and 0.85 on the same model (a probe of the conditions at crit2's
// own T and V): no critical point. crit2's PC-SAFT run on CO₂–n-decane
// doesn't finish in two minutes (the generator's limit) and prints nothing.
const recorded = {
	'PR methane+propane':            Tally{
		points: 49
		worst:  1.0
	}
	'PC-SAFT methane+propane':       Tally{
		points: 49
		worst:  1.0
	}
	'PR methane+decane':             Tally{
		points: 39
		worst:  1.0
	}
	'PC-SAFT methane+decane':        Tally{
		points: 55
		worst:  1.0
	}
	'PR carbon_dioxide+decane':      Tally{
		points: 50
		missed: 2
		worst:  1.0
	}
	'PC-SAFT carbon_dioxide+decane': Tally{}
}

fn test_critical_curves_against_thermoc() {
	for sv in load()! {
		s := sv.as_map()
		key := '${s['model']!.str()} ${s['system']!.as_array().map(it.str()).join('+')}'
		m := model_of(s)!
		mut tally := Tally{}
		for cv in s['curves']!.as_array() {
			curve := cv.as_array().map(it.as_array().map(it.f64()))
			for i, pt in curve {
				x1, t, p := pt[0], pt[2], pt[3] * 1e6
				// a pure end is the model's own critical point, not a mixture's
				if x1 < 1e-4 || x1 > 1.0 - 1e-4 {
					continue
				}
				// every fourth point and each curve's last: crit2 prints a
				// point every few thousandths in x₁, and each costs a
				// critical-point search
				if i % 4 != 0 && i != curve.len - 1 {
					continue
				}
				tally.points++
				cs := envelope.critical_points(m, [x1, 1.0 - x1]) or {
					println('  missed: x₁ ${x1}, crit2 ${t} K ${pt[3]} MPa; reflux refused: ${err.msg()}')
					tally.missed++
					continue
				}
				if cs.len == 0 {
					println('  missed: x₁ ${x1}, crit2 ${t} K ${pt[3]} MPa; reflux found none')
					tally.missed++
					continue
				}
				mut best := cs[0]
				for c in cs {
					if critical_gap(c, t, p) < critical_gap(best, t, p) {
						best = c
					}
				}
				mut st, mut sp := slope(curve, i, 2), slope(curve, i, 3)
				if i == 0 || i == curve.len - 1 {
					// a curve's end, or a point alone, has no central
					// difference: the model's own slope, at x₁ ± 1e-4
					st, sp = model_slope(m, x1, best)!
				}
				allow_t := st * half_digit + half_digit
				allow_p := (sp * half_digit + half_digit) * 1e6
				g := math.max(math.abs(best.t - t) / allow_t, math.abs(best.p - p) / allow_p)
				if critical_gap(best, t, p) > 0.05 {
					println('  missed: x₁ ${x1}, crit2 ${t} K ${pt[3]} MPa; reflux ${cs.map('${it.t:.4f} K ${it.p / 1e6:.4f} MPa ${it.stable}')}')
					tally.missed++
					continue
				}
				if !(g <= 1.0) {
					println('  beyond: x₁ ${x1}, crit2 ${t} K ${pt[3]} MPa; reflux ${best.t:.4f} K ${best.p / 1e6:.4f} MPa, ${g:.3g} of rounding')
					tally.beyond++
				}
				tally.worst = math.max(tally.worst, g)
			}
		}
		println('${key}: ${tally.points} points, ${tally.beyond} beyond rounding, ${tally.missed} missed, worst ${tally.worst:.3g} of rounding, finished ${s['finished']!.bool()}')
		r := recorded[key] or { panic('${key} is not recorded') }
		assert tally.points == r.points, key
		assert tally.beyond == 0, key
		assert tally.missed <= r.missed, key
		assert tally.worst <= r.worst, key
	}
}
