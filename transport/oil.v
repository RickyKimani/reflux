module transport

import math
import tdep

// A petroleum cut's transport (M16's D11, amended in step 12): nobody has measured it,
// so it's estimated from where the cut boils and how dense it is, as the rest of it is
// (components/petroleum.v):
// - the liquid's viscosity by C. H. Twu, Internally Consistent Correlation for
//   Predicting Liquid Viscosities of Petroleum Fractions, Industrial & Engineering
//   Chemistry Process Design and Development 24(4), 1287–1293 (1985): its kinematic
//   viscosity at 100 and 210 °F from the n-alkanes' and how much denser it is than the
//   one that boils where it does, and between and beyond them the ASTM's line (D341);
// - its density by Rackett's equation as C. F. Spencer and R. P. Danner write it
//   (Journal of Chemical and Engineering Data 17(2), 236–241, 1972), through its
//   density at 60 °F;
// - its surface tension by the American Petroleum Institute's procedure 10A3.2, from
//   Watson's K;
// - the gas's viscosity at low pressure by Lucas's own formula, for a molecule with no
//   dipole;
// - its vapour pressure, for Lucas's compressed liquid, by B. I. Lee and M. G. Kesler
//   (AIChE Journal 21(3), 510–527, 1975), and Zc and Vc by theirs too.
// There's no conductivity. docs/data-quality.md has how far each is from compounds'.

// Form is what a Correlated's coefficients go into: one of ChemSep's equations, or
// one of a cut's two estimates that none of those can write.
pub enum Form {
	equation
	twu
	lucas
}

// water_60f is water's density at 60 °F, kg/m³, which a specific gravity is over.
const water_60f = 999.016
const t_60f = 288.70555555555556 // K

// Twu's two temperatures, in degrees Rankine, as the rest of his correlation is.
const twu_t1 = 559.67 // 100 °F
const twu_t2 = 669.67 // 210 °F

// OilData is a cut as its transport is estimated: in SI, per mole.
pub struct OilData {
pub:
	name  string
	cas   string
	tb    f64 // K, at 1 atm
	sg    f64 // at 60 °F, over water's
	tc    f64
	pc    f64
	omega f64
	mw    f64
}

// new_oil is a cut's transport.
pub fn new_oil(d OilData) Pure {
	rt := r_gas * d.tc
	// Rackett's Z that has the liquid as dense as it is at 60 °F.
	rho := d.sg * water_60f / d.mw // mol/m³
	z := math.pow(d.pc / (rt * rho), 1.0 / (1.0 + math.pow(1.0 - t_60f / d.tc, 2.0 / 7.0)))
	k := math.cbrt(1.8 * d.tb) / d.sg
	liquid := tdep.Correlation{
		eq:   105
		a:    d.pc / rt
		b:    z
		c:    d.tc
		d:    2.0 / 7.0
		tmin: 0.0
		tmax: d.tc
	}
	z1, slope := twu_line(1.8 * d.tb, d.sg)
	zc := 0.2905 - 0.085 * d.omega
	mut sources := []Source{len: quantities.len, init: Source{
		why: '${d.name} (a petroleum cut) has no estimate of its ${quantities[index].key().replace('_', ' ')}'
	}}
	estimates := {
		Quantity.liquid_viscosity: Correlated{
			key:   'Twu'
			form:  .twu
			scale: 1.0
			c:     tdep.Correlation{
				a:    z1
				b:    slope
				c:    d.mw * d.pc / rt // the density's, by mass
				d:    z
				tc:   d.tc
				tmin: 0.0
				tmax: d.tc
			}
		}
		.vapour_viscosity:         Correlated{
			key:   'Lucas'
			form:  .lucas
			scale: 1.0
			c:     tdep.Correlation{
				a:    1e-7 / (0.176 * math.pow(d.tc / (math.pow(1e3 * d.mw, 3) * math.pow(1e-5 * d.pc,
					4)), 1.0 / 6.0))
				tc:   d.tc
				tmin: 0.0
				tmax: math.inf(1)
			}
		}
		.surface_tension:          Correlated{
			key:   'API 10A3.2'
			scale: 1.0
			c:     tdep.Correlation{
				eq:   106
				a:    0.6737 / k
				b:    1.232
				tc:   d.tc
				tmin: 0.0
				tmax: d.tc
			}
		}
		.liquid_density:           Correlated{
			key:   'Rackett'
			scale: 1.0
			c:     liquid
		}
		.vapour_pressure:          Correlated{
			key:   'Lee and Kesler'
			scale: 1.0
			c:     tdep.Correlation{
				eq:   101
				a:    math.log(d.pc) + 5.92714 + 15.2518 * d.omega + (1.28862 +
					13.4721 * d.omega) * math.log(d.tc)
				b:    -(6.09648 + 15.6875 * d.omega) * d.tc
				c:    -(1.28862 + 13.4721 * d.omega)
				d:    (0.169347 + 0.43577 * d.omega) / math.pow(d.tc, 6)
				e:    6.0
				tmin: 0.0
				tmax: d.tc
			}
		}
	}
	for q, c in estimates {
		sources[int(q)] = Source{
			has: true
			c:   c
		}
	}
	return Pure{
		name:    d.name
		cas:     d.cas
		tc:      d.tc
		pc:      d.pc
		vc:      zc * rt / d.pc
		zc:      zc
		omega:   d.omega
		mw:      d.mw
		dipole:  0.0
		oil:     true
		sources: sources
	}
}

// twu_viscosities is a cut's kinematic viscosity at 100 and 210 °F, cSt, its boiling
// point in degrees Rankine.
fn twu_viscosities(tb f64, sg f64) (f64, f64) {
	// The n-alkane that boils there.
	tc := tb / (0.533272 + 0.191017e-3 * tb + 0.779681e-7 * tb * tb - 0.284376e-10 * tb * tb * tb +
		0.959468e28 / math.pow(tb, 13))
	a := 1.0 - tb / tc
	sg0 := 0.843593 - 0.128624 * a - 3.36159 * a * a * a - 13749.5 * math.pow(a, 12)
	at_210 := math.exp(4.73227 - 27.0975 * a + 49.4491 * a * a - 50.4706 * math.pow(a, 4)) - 1.5
	at_100 := math.exp(0.801621 + 1.37179 * math.log(at_210))
	// And how a denser one differs from it.
	denser := sg - sg0
	x := math.abs(1.99873 - 56.7394 / math.sqrt(tb))
	bend := 21.1141 * denser * denser / math.sqrt(tb)
	return moved(at_100, 1.33932 * x * denser - bend, 450.0 / tb), moved(at_210, x * denser - bend,
		450.0 / tb)
}

// moved is an n-alkane's viscosity taken to a denser cut's.
fn moved(nu f64, f f64, shift f64) f64 {
	by := (1.0 + 2.0 * f) / (1.0 - 2.0 * f)
	return math.exp(math.log(nu + shift) * by * by) - shift
}

// twu_line is the ASTM's line through a cut's two viscosities: ln ln Z at 100 °F, and
// its slope in ln T.
fn twu_line(tb f64, sg f64) (f64, f64) {
	nu1, nu2 := twu_viscosities(tb, sg)
	z1, z2 := astm(nu1), astm(nu2)
	return z1, (z1 - z2) / math.log(twu_t1 / twu_t2)
}

// astm is ln ln Z of a kinematic viscosity, cSt.
fn astm(nu f64) f64 {
	return math.log(math.log(nu + 0.7 + math.exp(-1.47 - 1.84 * nu - 0.51 * nu * nu)))
}

// twu is a cut's liquid viscosity at T, Pa·s: the kinematic one on its line, times its
// density.
fn twu(c tdep.Correlation, t f64) f64 {
	z := math.exp(math.exp(c.a + c.b * math.log(1.8 * t / twu_t1))) - 0.7
	nu := z - math.exp(-0.7487 - 3.295 * z + 0.6119 * z * z - 0.3193 * z * z * z)
	return 1e-6 * nu * c.c / math.pow(c.d, 1.0 + math.pow(1.0 - t / c.tc, 2.0 / 7.0))
}
