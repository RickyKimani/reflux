module flowsheet

import math
import quantity

// What a unit holds as a run goes through time (M13's D18), which a steady solve
// reads past: a flash drum given a volume, a tank, and a reactor, which has one.

// Shape is how a vessel's cylinder stands, its ends flat.
pub enum Shape {
	upright
	lying
}

// Holdup is a vessel that holds what's in it.
pub struct Holdup {
pub:
	volume f64 // m³
	shape  Shape
	// ratio is its height, or a lying one's length, over its diameter.
	ratio f64 = 3.0
	// held keeps its pressure steady in a run, by what leaves it: a drum's vapour,
	// or, of a full reactor, everything. Else what it holds sets it.
	held bool
	// full is a vessel with no gas space of its own: its contents fill it.
	full bool
	// open is a tank open above its liquid, whose level alone moves.
	open bool
	// level is how high its liquid stands at the start, over its whole height,
	// where a run starts from the steady answer.
	level f64 = 0.5
	// assumed is a level the file doesn't give: half full, or empty where the steady
	// answer has no liquid.
	assumed bool
	own     ?OwnStart
	drawn   []Drawn
}

// Drawn is an outlet given a flow in a run, mol/s, or kg/s by mass.
pub struct Drawn {
pub:
	port    string
	flow    f64
	by_mass bool
}

// OwnStart is what a vessel holds at the start of a run that doesn't start from the
// steady answer: its T and mole fractions, and how much, or its P and its level.
pub struct OwnStart {
pub:
	t      f64
	z      []f64
	amount f64 // mol, or 0 with p
	p      f64
}

// Holds is a unit that may hold something in a run.
pub interface Holds {
	// holdup is its vessel, if it has one.
	holdup() ?Holdup
}

// VesselState is what a vessel is at an instant of a run.
pub struct VesselState {
pub:
	t      f64
	p      f64
	level  f64 // its liquid's height over its whole height
	amount f64 // mol
}

const amount_dim = quantity.dim(0, 0, 0, 0, 1, 0)
const kv_dim = quantity.dim(0, 3, -1, 0, 0, 0)

// drawn_key is the key an outlet's flow in a run is given by.
fn drawn_key(port string) string {
	return if port == 'out' { 'outlet_flow' } else { '${port}_flow' }
}

// read_drawn reads which of a unit's outlets are given a flow.
fn read_drawn(mut s Section, ports []string) ![]Drawn {
	mut out := []Drawn{}
	for port in ports {
		key := drawn_key(port)
		if s.has(key) {
			f := s.quantity_either(key, .molar_flow, .mass_flow)!
			if !(f.value >= 0.0) {
				return s.fail(key, "a flow out of it can't be below 0", [])
			}
			out << Drawn{port, f.value, f.dim == .mass_flow}
		}
	}
	return out
}

// read_start reads a vessel's own start: T, mole_fractions, and an amount or a P.
fn read_start(mut s Section) !OwnStart {
	mut t := s.child('start')!
	t.components = s.components
	t.spreads = s.spreads
	z := t.by_component('mole_fractions', .fraction)!
	sum := math.abs(sum_of(z) - 1.0)
	if !t.probe.on && !t.lacks_any() && !(sum <= 1e-6) {
		return t.fail('mole_fractions', 'they sum to ${to_figures(sum_of(z), 12)}, not 1', [])
	}
	temperature := t.quantity('T', .temperature)!
	given := t.one_of(['amount', 'P'])!
	mut amount, mut p := 0.0, 0.0
	if given == 'amount' {
		amount = t.measure('amount', amount_dim, 'an amount')!
		if !(amount > 0.0) {
			return t.fail('amount', 'a vessel starts with something in it', [])
		}
	} else {
		p = t.quantity('P', .pressure)!
	}
	t.finish()!
	return OwnStart{temperature, z.map(it / sum_of(z)), amount, p}
}

fn sum_of(x []f64) f64 {
	mut out := 0.0
	for v in x {
		out += v
	}
	return out
}

// read_vessel reads a cylinder a unit holds its contents in, volume and all.
fn read_vessel(mut s Section) !Holdup {
	volume := s.measure('volume', quantity.dim(0, 3, 0, 0, 0, 0), 'a volume')!
	if !(volume > 0.0) {
		return s.fail('volume', 'a volume of ${volume} m³', [])
	}
	shape := if s.has('shape') && s.chosen('shape', ['upright', 'lying'])! == 'lying' {
		Shape.lying
	} else {
		Shape.upright
	}
	ratio := if s.has('height_to_diameter') { s.number('height_to_diameter')! } else { 3.0 }
	if !(ratio > 0.0) || !math.is_finite(ratio) {
		return s.fail('height_to_diameter', 'a height ${ratio} times its diameter', [])
	}
	level := if s.has('level') { s.share('level')! } else { 0.5 }
	mut own := ?OwnStart(none)
	if s.has('start') {
		own = read_start(mut s)!
	}
	return Holdup{
		volume: volume
		shape:  shape
		ratio:  ratio
		level:  level
		own:    own

		assumed: !s.has('level')
	}
}

// drum_holdup is a flash drum's vessel.
fn drum_holdup(mut s Section) !Holdup {
	vessel := read_vessel(mut s)!
	held := s.has('pressure') && s.chosen('pressure', ['free', 'held'])! == 'held'
	return Holdup{
		...vessel
		held:  held
		drawn: read_drawn(mut s, ['vapour', 'liquid'])!
	}
}

// full_vessel reads the vessel of a unit whose contents fill its volume, a stirred
// reactor's (M13 step 14): held at its pressure by what leaves it, unless it's free.
pub fn (mut s Section) full_vessel(volume f64) !Holdup {
	held := !(s.has('pressure') && s.chosen('pressure', ['free', 'held'])! == 'free')
	mut own := ?OwnStart(none)
	if s.has('start') {
		got := read_start(mut s)!
		if got.amount > 0.0 {
			return s.fail('start', 'its contents fill it, so its P says how much there is: give P, not an amount',
				[])
		}
		own = got
	}
	return Holdup{
		volume: volume
		held:   held
		full:   true
		own:    own
		drawn:  read_drawn(mut s, ['out'])!
	}
}

// Characteristic is how a valve's flow follows its opening.
pub enum Characteristic {
	linear
	equal_percentage
}

// Sizing is a valve whose flow in a run is what its opening and the pressures either
// side let through (D20), which a steady solve reads past.
pub struct Sizing {
pub:
	opening f64
	// kv is its flow coefficient, wide open: m³/s of water at 1 bar's drop. 0 is
	// whatever passes the steady answer's flow at this opening.
	kv   f64
	kind Characteristic
	xt   f64 = 0.7 // the pressure drop, over its inlet's, that chokes it on air
	fl   f64 = 0.9 // how much of its pressure drop a liquid wins back
}

// read_sizing reads a valve's opening and size.
fn read_sizing(mut s Section) !Sizing {
	opening := s.share('opening')!
	kv := if s.has('Kv') { s.measure('Kv', kv_dim, 'a Kv')! } else { 0.0 }
	if s.has('Kv') && !s.probe.on && !(kv > 0.0) {
		return s.fail('Kv', 'a valve passes something wide open', [])
	}
	kind := if s.has('characteristic')
		&& s.chosen('characteristic', ['linear', 'equal percentage'])! == 'equal percentage' {
		Characteristic.equal_percentage
	} else {
		Characteristic.linear
	}
	mut most := [0.7, 0.9]
	for k, key in ['xT', 'FL'] {
		if s.has(key) {
			most[k] = s.share(key)!
			if !(most[k] > 0.0) {
				return s.fail(key, "it's above 0", [])
			}
		}
	}
	return Sizing{opening, kv, kind, most[0], most[1]}
}
