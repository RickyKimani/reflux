module components

import math
import quantity

// A distillation curve cut up (M16's D8 and D10): an oil's true boiling points
// against how much of it has distilled, by volume, in equal cuts, each with the mean
// boiling point of its part of the curve and the density that Watson's K gives it. The
// one K they all have is what makes their densities add up to the whole's.
//
// ASTM D86's temperatures are of a plain distillation, whose vapour has more in it
// than what's boiling. They're turned into true ones by the method of the API's
// Technical Data Book of 1987, M. R. Riazi and T. E. Daubert's: at each of seven
// distilled volumes, a·T^b, both in kelvins. The constants and an example worked by it
// are in J. P. Wauquier's Petroleum Refining 1, Éditions Technip.

// CurveKind is what a curve's temperatures are.
pub enum CurveKind {
	tbp // true boiling points
	d86 // ASTM D86's
}

// curve_kinds are the kinds as a file writes them.
pub const curve_kinds = {
	'TBP': CurveKind.tbp
	'D86': .d86
}

// name is a kind as a file writes it.
pub fn (k CurveKind) name() string {
	return if k == .tbp { 'TBP' } else { 'D86' }
}

// D86Point is where the API's method turns an ASTM D86 temperature into a true one.
struct D86Point {
	distilled f64 // by volume
	a         f64
	b         f64
}

const d86_points = [
	D86Point{0.0, 0.9177, 1.0019},
	D86Point{0.1, 0.5564, 1.0900},
	D86Point{0.3, 0.7617, 1.0425},
	D86Point{0.5, 0.9013, 1.0176},
	D86Point{0.7, 0.8821, 1.0226},
	D86Point{0.9, 0.9552, 1.0110},
	D86Point{0.95, 0.8177, 1.0355},
]

// CurveData is a curve as it was measured: how much had distilled, as fractions of the
// volume, at each temperature, K; the whole's specific gravity; and how many cuts.
pub struct CurveData {
pub:
	name         string
	kind         CurveKind
	distilled    []f64
	temperatures []f64
	sg           f64
	cuts         int
}

// CurvePoint is a point of a curve of true boiling points.
pub struct CurvePoint {
pub:
	distilled f64
	t         f64 // K
}

// Assay is a curve cut up. Its cuts are each 1/n of the volume, in the order they
// boil, and mass and mole are the shares of the whole each one is.
pub struct Assay {
pub:
	name   string
	data   CurveData
	curve  []CurvePoint // of true boiling points, from nothing distilled to all of it
	watson f64
	cuts   []Cut
	mass   []f64
	mole   []f64
	mw     f64      // the whole's, kg/mol
	notes  []string // what was done to the curve to have all of it
}

// cut_name is the name of an assay's cut, from 1.
pub fn cut_name(assay string, k int) string {
	return '${assay}_${k}'
}

// cut_up makes a curve's cuts. It fails for a curve that isn't one, and where the API's
// method gives one that falls.
pub fn cut_up(d CurveData) !Assay {
	if d.cuts < 1 || d.cuts > max_cuts {
		return no_cut('cuts', '${d.cuts} cuts: a curve is cut into 1 to ${max_cuts}')
	}
	if !(d.sg > 0.0) || !math.is_finite(d.sg) {
		return no_cut('specific_gravity', 'a specific gravity is over 0, not ${d.sg}')
	}
	measured := checked_curve(d)!
	mut notes := []string{}
	mut curve := if d.kind == .d86 { true_curve(measured, mut notes)! } else { measured.clone() }
	curve = carried(curve, mut notes)
	n := d.cuts
	mut tb := []f64{cap: n}
	for k in 0 .. n {
		tb << mean_between(curve, f64(k) / n, f64(k + 1) / n)
	}
	// Σ SGᵢ/n = SG with SGᵢ = (1.8·Tbᵢ)^⅓/K.
	mut roots := 0.0
	for t in tb {
		roots += math.cbrt(1.8 * t)
	}
	k := roots / n / d.sg
	mut cuts := []Cut{cap: n}
	for i, t in tb {
		c := characterise(name: cut_name(d.name, i + 1), tb: t, sg: math.cbrt(1.8 * t) / k) or {
			return no_cut('', 'its cut ${i + 1}, of ${n}: ${err.msg()}')
		}
		cuts << Cut{
			...c
			assay: d.name
		}
	}
	// Equal volumes, so each one's mass is as its density and its moles as that over M.
	mut mass := []f64{len: n, init: cuts[index].sg}
	mut mole := []f64{len: n, init: cuts[index].sg / cuts[index].mw}
	whole, moles := total(mass), total(mole)
	for i in 0 .. n {
		mass[i] /= whole
		mole[i] /= moles
	}
	return Assay{
		name:   d.name
		data:   d
		curve:  curve
		watson: k
		cuts:   cuts
		mass:   mass
		mole:   mole
		mw:     whole / moles
		notes:  notes
	}
}

fn total(x []f64) f64 {
	mut out := 0.0
	for v in x {
		out += v
	}
	return out
}

// checked_curve is a curve's points as they were given, if they are one: at least two,
// each with more distilled than the last, and none at a lower temperature.
fn checked_curve(d CurveData) ![]CurvePoint {
	if d.distilled.len != d.temperatures.len {
		return no_cut('temperatures', '${d.distilled.len} distilled volumes and ${d.temperatures.len} temperatures: a curve has one of each at every point')
	}
	if d.distilled.len < 2 {
		return no_cut('distilled', 'a curve has at least two points')
	}
	mut out := []CurvePoint{cap: d.distilled.len}
	for i, v in d.distilled {
		t := d.temperatures[i]
		if !(v >= 0.0 && v <= 1.0) {
			return no_cut('distilled', '${percent(v)} distilled is not from 0 to 100 %')
		}
		if !(t > 0.0) || !math.is_finite(t) {
			return no_cut('temperatures', '${quantity.said(t, .temperature)} at ${percent(v)} distilled is no temperature')
		}
		if i > 0 && !(v > d.distilled[i - 1]) {
			return no_cut('distilled', '${percent(v)} distilled comes after ${percent(d.distilled[i - 1])}: each point has more distilled than the last')
		}
		if i > 0 && !(t >= d.temperatures[i - 1]) {
			return no_cut('temperatures', "${quantity.said(t, .temperature)} at ${percent(v)} distilled is below the ${quantity.said(d.temperatures[i - 1], .temperature)} at ${percent(d.distilled[i - 1])}: a curve doesn't fall")
		}
		out << CurvePoint{v, t}
	}
	return out
}

// volume_slack is how near two distilled volumes are the same one: "95 %" is read as
// 95·0.01, which isn't 0.95 to the last bit.
const volume_slack = 1e-9

// true_curve is an ASTM D86 curve's true boiling points, at the volumes the API's
// method has within what was measured. Between two measured points the D86 temperature
// is on the straight line between them.
fn true_curve(measured []CurvePoint, mut notes []string) ![]CurvePoint {
	first, last := measured[0].distilled, measured.last().distilled
	mut out := []CurvePoint{}
	for p in d86_points {
		if p.distilled < first - volume_slack || p.distilled > last + volume_slack {
			continue
		}
		t := p.a * math.pow(at_volume(measured, p.distilled), p.b)
		if out.len > 0 && !(t >= out.last().t) {
			return no_cut('temperatures', "the API's method gives a true boiling point of ${quantity.said(t, .temperature)} at ${percent(p.distilled)} distilled, below its ${quantity.said(out.last().t, .temperature)} at ${percent(out.last().distilled)}: the curve is too flat there for it. Leave out what was measured past ${percent(out.last().distilled)}, or give true boiling points")
		}
		out << CurvePoint{p.distilled, t}
	}
	if out.len < 2 {
		return no_cut('distilled', "the API's method turns a D86 temperature into a true one at ${d86_points.map(percent(it.distilled)).join(', ')} distilled, and fewer than two of those are within ${percent(first)} to ${percent(last)}")
	}
	notes << "its D86 temperatures are turned into true boiling points by the API's method (Riazi and Daubert's)"
	if last > d86_points.last().distilled + volume_slack {
		notes << 'the method stops at ${percent(d86_points.last().distilled)} distilled, so what was measured past it is left out'
	}
	return out
}

// carried is a curve from nothing distilled to all of it: past its first and last
// points, the straight lines through its first two and its last two.
fn carried(curve []CurvePoint, mut notes []string) []CurvePoint {
	mut out := curve.clone()
	n := out.len
	mut ends := []string{}
	if out[0].distilled > 0.0 {
		slope := (out[1].t - out[0].t) / (out[1].distilled - out[0].distilled)
		ends << 'below ${percent(out[0].distilled)}'
		out.prepend(CurvePoint{0.0, out[0].t - slope * out[0].distilled})
	}
	if curve[n - 1].distilled < 1.0 {
		a, b := curve[n - 2], curve[n - 1]
		slope := (b.t - a.t) / (b.distilled - a.distilled)
		ends << 'past ${percent(b.distilled)}'
		out << CurvePoint{1.0, b.t + slope * (1.0 - b.distilled)}
	}
	if ends.len > 0 {
		notes << 'it carries on in a straight line ${ends.join(' and ')}'
	}
	return out
}

// at_volume is a curve's temperature with this much distilled, on straight lines
// between its points.
fn at_volume(curve []CurvePoint, v f64) f64 {
	for i in 1 .. curve.len {
		a, b := curve[i - 1], curve[i]
		if v <= b.distilled {
			return a.t + (b.t - a.t) * (v - a.distilled) / (b.distilled - a.distilled)
		}
	}
	return curve.last().t
}

// mean_between is a curve's mean temperature from one distilled volume to another:
// exact, since it's straight between its points.
fn mean_between(curve []CurvePoint, from f64, to f64) f64 {
	mut area := 0.0
	for i in 1 .. curve.len {
		a := math.max(curve[i - 1].distilled, from)
		b := math.min(curve[i].distilled, to)
		if b > a {
			area += (b - a) * 0.5 * (at_volume(curve, a) + at_volume(curve, b))
		}
	}
	return area / (to - from)
}

// percent is a fraction as a percentage, for a message.
fn percent(x f64) string {
	return '${(math.round(x * 1e6) / 1e4).str().trim_string_right('.0')} %'
}
