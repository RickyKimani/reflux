module components

import math
import quantity

// Petroleum cuts (M16's D8 to D11): an oil's fraction, known by where it boils
// and how dense it is, made into a compound's record, so that nothing after has to
// know it isn't one. What isn't given is estimated, and says so:
// - Tc, Pc, ω and the ideal gas's Cp by M. G. Kesler and B. I. Lee, Improve
//   Prediction of Enthalpy of Fractions, Hydrocarbon Processing 55(3), 153–158
//   (1976), ω at a reduced boiling point up to 0.8 by their vapour pressure's
//   equation, AIChE Journal 21(3), 510–527 (1975);
// - the molar mass by M. R. Riazi and T. E. Daubert, Characterization Parameters
//   for Petroleum Fractions, Industrial & Engineering Chemistry Research 26(4),
//   755–759 (1987).
// docs/design.md has each formula, and docs/data-quality.md how far each is from
// the compounds reflux has.

// one_atm is where a normal boiling point is, Pa.
const one_atm = 101325.0

// The API gravity's definition, 141.5/SG − 131.5.
const api_top = 141.5
const api_shift = 131.5

// The range Riazi and Daubert's molar mass was made for: 20 to 560 °C, and a specific
// gravity of 0.630 to 0.973 (API 14 to 93). Kesler and Lee's paper gives none that
// we've found, so a cut outside this one has its warning for them all.
const cut_tb_min = 293.15
const cut_tb_max = 833.15
const cut_sg_min = 0.630
const cut_sg_max = 0.973

// Where Kesler and Lee's Cp has been held to compounds' own, K: V. L. Malyshev and E. F.
// Moiseeva found it 3.5% off on average for the n-alkanes from C7 to C40, 200 to 1000 K
// (Journal of Chemical and Petroleum Engineering 59(2), 405–426, 2025).
const cut_cp_tmin = 200.0
const cut_cp_tmax = 1000.0

// The most cuts a curve is cut into: each is a compound in every flash.
pub const max_cuts = 50

// CutError is why a cut or a curve isn't one, and which of its data is at fault, by its
// key in a file, or '' for the whole.
pub struct CutError {
	Error
pub:
	about  string
	reason string
}

// msg makes CutError an IError.
pub fn (e CutError) msg() string {
	return e.reason
}

fn no_cut(about string, reason string) IError {
	return CutError{
		about:  about
		reason: reason
	}
}

// CutData is what's known of a cut, in SI: where it boils at 1 atm and its specific
// gravity at 60 °F over water's, then whatever has been measured, which is used in
// place of its estimate and in the estimates that rest on it.
pub struct CutData {
pub:
	name  string
	tb    f64 // K
	sg    f64
	mw    ?f64 // kg/mol
	tc    ?f64 // K
	pc    ?f64 // Pa
	omega ?f64
}

// Cut is a cut with everything a cubic equation of state needs.
pub struct Cut {
pub:
	name   string
	tb     f64 // K
	sg     f64
	watson f64 // Watson's K, (1.8·Tb)^⅓/SG with Tb in kelvins: about 12.7 for a paraffin, 10 for an aromatic
	mw     f64 // kg/mol
	tc     f64 // K
	pc     f64 // Pa
	omega  f64
	// cp is the ideal gas's a + b·T + c·T², J/(mol·K).
	cp [3]f64
	// estimated are which of mw, tc, pc and omega are estimates, by those names.
	estimated []string
	// outside says where it's beyond what its estimates were made for, if it is.
	outside []string
	assay   string // the curve it was cut from, or ''
}

// watson_k is Watson's characterisation factor of a boiling point, K, and a specific
// gravity.
pub fn watson_k(tb f64, sg f64) f64 {
	return math.cbrt(1.8 * tb) / sg
}

// sg_of_api is the specific gravity of an API gravity.
pub fn sg_of_api(api f64) f64 {
	return api_top / (api + api_shift)
}

// kesler_lee_tc is a cut's critical temperature, K.
fn kesler_lee_tc(tb f64, sg f64) f64 {
	return 189.8 + 450.6 * sg + (0.4244 + 0.1174 * sg) * tb + (0.1441 - 1.0069 * sg) * 1e5 / tb
}

// kesler_lee_pc is a cut's critical pressure, Pa.
fn kesler_lee_pc(tb f64, sg f64) f64 {
	a := 5.689 - 0.0566 / sg
	b := 0.43639 + 4.1216 / sg + 0.21343 / (sg * sg)
	c := 0.47579 + 1.182 / sg + 0.15302 / (sg * sg)
	d := 2.4505 + 9.9099 / (sg * sg)
	return 1e5 * math.exp(a - b * 1e-3 * tb + c * 1e-6 * tb * tb - d * 1e-10 * tb * tb * tb)
}

// riazi_daubert_mw is a cut's molar mass, kg/mol.
fn riazi_daubert_mw(tb f64, sg f64) f64 {
	return 1e-3 * 42.965 * math.exp(2.097e-4 * tb - 7.78712 * sg + 2.08476e-3 * tb * sg) * math.pow(tb,
		1.26007) * math.pow(sg, 4.98308)
}

// lee_kesler_omega is a cut's acentric factor: what makes Lee and Kesler's vapour
// pressure 1 atm at its boiling point, or above a reduced boiling point of 0.8, Kesler
// and Lee's fit.
fn lee_kesler_omega(tb f64, tc f64, pc f64, k f64) f64 {
	t := tb / tc
	if t > 0.8 {
		return -7.904 + 0.1352 * k - 0.007465 * k * k + 8.359 * t + (1.408 - 0.01063 * k) / t
	}
	t6 := t * t * t * t * t * t
	f0 := 5.92714 - 6.09648 / t - 1.28862 * math.log(t) + 0.169347 * t6
	f1 := 15.2518 - 15.6875 / t - 13.4721 * math.log(t) + 0.43577 * t6
	return (-math.log(pc / one_atm) - f0) / f1
}

// kesler_lee_cp is a cut's ideal gas's Cp as a + b·T + c·T², J/(mol·K), T in K. Theirs
// is by mass, with a correction for a K from 10 to 12.8.
fn kesler_lee_cp(k f64, omega f64, mw f64) [3]f64 {
	mut part := 0.0
	if k > 10.0 && k < 12.8 {
		part = (12.8 - k) * (10.0 - k) / (10.0 * omega)
		part *= part
	}
	a := -1.41779 + 0.11828 * k - part * (1.09223 - 2.48245 * omega)
	b := -(6.99724 - 8.69326 * k + 0.27715 * k * k) * 1e-4 + part * (3.434 - 7.14 * omega) * 1e-3
	c := -2.2582e-6 + part * (7.2661 - 9.2561 * omega) * 1e-7
	// kJ/(kg·K) to J/(mol·K).
	m := 1e3 * mw
	return [m * a, m * b, m * c]!
}

// characterise estimates what isn't given of a cut. It fails where there's no such
// fluid: a boiling point or density that isn't one, or estimates that aren't.
pub fn characterise(d CutData) !Cut {
	if !(d.tb > 0.0) || !math.is_finite(d.tb) {
		return no_cut('boiling_point', "it can't boil at ${quantity.said(d.tb, .temperature)}")
	}
	if !(d.sg > 0.0) || !math.is_finite(d.sg) {
		return no_cut('specific_gravity', 'a specific gravity is over 0, not ${d.sg}')
	}
	mut estimated := []string{}
	mw := d.mw or {
		estimated << 'mw'
		riazi_daubert_mw(d.tb, d.sg)
	}
	tc := d.tc or {
		estimated << 'tc'
		kesler_lee_tc(d.tb, d.sg)
	}
	pc := d.pc or {
		estimated << 'pc'
		kesler_lee_pc(d.tb, d.sg)
	}
	k := watson_k(d.tb, d.sg)
	if !(tc > d.tb) || !math.is_finite(tc) {
		return no_cut(if 'tc' in estimated { 'boiling_point' } else { 'critical_temperature' }, 'its critical temperature, ${quantity.said(tc, .temperature)}${by_estimate(estimated, 'tc')}, is not above its boiling point, ${quantity.said(d.tb, .temperature)}')
	}
	if !(pc > one_atm) || !math.is_finite(pc) {
		return no_cut(if 'pc' in estimated { 'boiling_point' } else { 'critical_pressure' }, 'its critical pressure, ${quantity.said(pc, .pressure)}${by_estimate(estimated, 'pc')}, is not above the ${quantity.said(one_atm, .pressure)} it boils at')
	}
	if !(mw > 0.0) || !math.is_finite(mw) {
		return no_cut(if 'mw' in estimated { 'boiling_point' } else { 'molar_mass' }, "its molar mass, ${1e3 * mw:.4g} g/mol${by_estimate(estimated, 'mw')}, is no oil's")
	}
	omega := d.omega or {
		estimated << 'omega'
		lee_kesler_omega(d.tb, tc, pc, k)
	}
	cp := kesler_lee_cp(k, omega, mw)
	// A cut's own numbers can be finite and still make a gas that cools as it's heated.
	for t in [cut_cp_tmin, 298.15, 600.0, cut_cp_tmax] {
		at := cp[0] + cp[1] * t + cp[2] * t * t
		if !(at > 0.0) || !math.is_finite(at) {
			return no_cut('', "no gas has the heat capacity its estimate gives, ${at:.4g} J/(mol·K) at ${quantity.said(t, .temperature)}: a boiling point of ${quantity.said(d.tb, .temperature)} and a specific gravity of ${d.sg:.4g} aren't an oil's")
		}
	}
	mut outside := []string{}
	if d.tb < cut_tb_min || d.tb > cut_tb_max {
		outside << 'it boils at ${quantity.said(d.tb, .temperature)}, and they were made for ${quantity.said(cut_tb_min, .temperature)} to ${quantity.said(cut_tb_max, .temperature)}'
	}
	if d.sg < cut_sg_min || d.sg > cut_sg_max {
		outside << 'its specific gravity is ${d.sg:.4g}, and they were made for ${cut_sg_min} to ${cut_sg_max}'
	}
	return Cut{
		name:      d.name
		tb:        d.tb
		sg:        d.sg
		watson:    k
		mw:        mw
		tc:        tc
		pc:        pc
		omega:     omega
		cp:        cp
		estimated: estimated
		outside:   if estimated.len > 0 { outside } else { []string{} }
	}
}

fn by_estimate(estimated []string, key string) string {
	return if key in estimated { ' by its estimate' } else { '' }
}

// cut_id begins what a cut's record has where a compound's has its CAS number.
const cut_id = 'cut:'

// is_cut is whether a compound's record is a petroleum cut's.
pub fn (r Record) is_cut() bool {
	return r.ids.cas.starts_with(cut_id)
}

// called is a compound as a message names it: by its name and its CAS number, or a
// cut by its name and what it is.
pub fn (r Record) called() string {
	return if r.is_cut() { '${r.name} (a petroleum cut)' } else { '${r.name} (${r.ids.cas})' }
}

// record is the cut as a compound's: its constants and its ideal gas's Cp, and no
// formula, heat of formation or groups, since any of those would be invented (D11).
pub fn (c Cut) record() Record {
	kesler := 'Kesler and Lee 1976, from its boiling point and specific gravity'
	riazi := 'Riazi and Daubert 1987, from its boiling point and specific gravity'
	mut sources := map[string]string{}
	for key in c.estimated {
		sources['constants.${key}'] = if key == 'mw' { riazi } else { kesler }
	}
	sources['correlations.ideal_gas_cp'] = kesler
	return Record{
		name:         c.name
		source:       'the file'
		ids:          Ids{
			cas: '${cut_id}${c.name}'
		}
		constants:    Constants{
			tc:    c.tc
			pc:    c.pc
			omega: c.omega
			mw:    c.mw
			tb:    c.tb
		}
		parameters:   Parameters{
			specific_gravity: c.sg
		}
		correlations: Correlations{
			ideal_gas_cp: CorrelationData{
				eq:     100
				coeffs: [1e3 * c.cp[0], 1e3 * c.cp[1], 1e3 * c.cp[2]]
				tmin:   cut_cp_tmin
				tmax:   cut_cp_tmax
				units:  'J/kmol/K'
			}
		}
		sources:      sources
	}
}

// known is find by what a pair names a compound by, which for a cut is its record's id.
fn (db Database) known(q string) !Record {
	return db.own[q.trim_string_left(cut_id)] or { db.find(q)! }
}

// with_cuts is the database with a file's own cuts in it, found by their names.
pub fn (db Database) with_cuts(cuts []Cut) Database {
	mut own := map[string]Record{}
	for c in cuts {
		own[c.name] = c.record()
	}
	return Database{
		...db
		own: own
	}
}
