module reactors

import flowsheet
import kinetics
import thermo

// A stirred reactor through time (M13 step 14): what it holds reacts at its contents'
// own T, P and composition, and they change as it does.

// holdup is its vessel: its volume, full.
pub fn (c Cstr) holdup() ?flowsheet.Holdup {
	return c.holds
}

// heat is what it's kept by: a temperature, K, or 0 with a duty, W, which an adiabatic
// one's is 0. An isothermal one with no T of its own keeps its inlet's.
pub fn (c Cstr) heat() (f64, f64, bool) {
	return match c.thermal {
		.isothermal { c.t, 0.0, true }
		.adiabatic { 0.0, 0.0, false }
		.duty { 0.0, c.duty, false }
	}
}

// Making is its reactions, for one run.
pub struct Making {
	volume f64
mut:
	src Source
}

// Made is what they make of each component, mol/s, and how that moves with each amount
// held (a row for each component), T and P.
pub struct Made {
pub:
	n  []f64
	by []f64
	t  []f64
	p  []f64
}

// making is its reactions on a fluid, checked as a steady solve checks them.
pub fn (c Cstr) making(fl thermo.Fluid) !Making {
	if c.thermal != .isothermal {
		c.has_heats(fl)!
	}
	return Making{
		volume: c.volume
		src:    new_source(c.name, c.k, c.reactions, c.loading, fl.helmholtz()!)!
	}
}

// conserved are its elements, as rows over the components.
pub fn (c Cstr) conserved() [][]f64 {
	return kinetics.element_rows(c.k.species)
}

// at is what they make where it holds n, all of it one phase.
pub fn (mut m Making) at(t f64, p f64, n []f64, derivs bool) !Made {
	nc := n.len
	st := m.src.state(t, p, n)!
	mut s := []f64{len: nc}
	m.src.at(st, mut s)!
	mut by := []f64{len: nc * nc}
	mut dt := []f64{len: nc}
	mut dp := []f64{len: nc}
	if derivs {
		mut total := 0.0
		for x in n {
			total += x
		}
		m.src.derivs(st, total, mut by, mut dt, mut dp)
	}
	return Made{
		n:  s.map(it * m.volume)
		by: by.map(it * m.volume)
		t:  dt.map(it * m.volume)
		p:  dp.map(it * m.volume)
	}
}
