module flowsheet

import expr
import kinetics
import math
import quantity

// Energies is a unit that names its energy streams before it calculates
// (M8's D3), so that an expression can name them: reactor.duty, pump.work.
// Each name is one its Outcome.energy gives. A unit without it has none to
// name, as a mixer has none.
pub interface Energies {
	energy_ports() []string
}

// Measure is what a flowsheet variable measures.
enum Measure {
	t      // a stream's T, K
	p      // its P, Pa
	f      // its total molar flow, mol/s
	h      // its molar enthalpy, J/mol
	vf     // its vapour fraction
	n      // a component's molar flow, mol/s
	y      // a component's mole fraction, of the whole stream
	energy // a unit's energy stream, W
	// What a vessel holds (M13's D18): its T and P, which a steady solve has too,
	// and its level and amount, which only a run through time does.
	held_t
	held_p
	level
	amount
}

// Slot is where one of an expression's inputs comes from.
struct Slot {
	stream    string
	unit      int = -1
	measure   Measure
	component int
	// cuts is how many components from that one on a curve's name is, and 1 for a
	// component's own.
	cuts   int = 1
	energy string
}

// flow is a component's flow of a stream's, or a curve's cuts' together.
fn (s Slot) flow(flows []f64) f64 {
	mut out := flows[s.component]
	for k in 1 .. s.cuts {
		out += flows[s.component + k]
	}
	return out
}

// flow_row is the same of how a stream's flows move, a row of m for each component.
fn (s Slot) flow_row(n []f64, m int) []f64 {
	mut out := n[s.component * m..(s.component + 1) * m].clone()
	for k in 1 .. s.cuts {
		for j in 0 .. m {
			out[j] += n[(s.component + k) * m + j]
		}
	}
	return out
}

// Variables is what an expression over a flowsheet may name (M8's D3), and
// where each name's value comes from in a solution:
// - each stream's T, P, F (its molar flow), h (its molar enthalpy) and vf
//   (its vapour fraction), and each component's flow n[…] and mole
//   fraction y[…], product.n[CH4], a distillation curve's being its cuts' together;
// - each unit's energy streams by their names, reactor.duty, pump.work;
// - each vessel's T, P, level and amount, drum.level.
pub struct Variables {
pub:
	context expr.Context
mut:
	slots []Slot
}

// variables are a flowsheet's names for expressions. members name the
// components as an expression writes them back, and keys give every name a
// component is known by. spreads are the curves' names, each its cuts' together.
fn (f Flowsheet) variables(components []string, known map[string]int, spreads []Spread) Variables {
	mut members, mut keys := components.clone(), known.clone()
	for x in spreads {
		keys[x.name] = members.len
		members << x.name
	}
	t := quantity.Dimension.temperature.dim()
	pressure := quantity.Dimension.pressure.dim()
	flow := quantity.Dimension.molar_flow.dim()
	enthalpy := quantity.Dimension.molar_enthalpy.dim()
	power := quantity.Dimension.power.dim()
	mut variables := []expr.Variable{}
	mut families := []expr.Family{}
	mut scalar := []Slot{}
	mut scopes := []expr.Scope{}
	// Each scope's place by its name: found by a list's search for every
	// unit, it was O(units × streams), most of a 1,050-unit file's load
	// (M14 step 2).
	mut scope_of := map[string]int{}
	streams := f.stream_names()
	for name in streams {
		scope_of[name] = scopes.len
		scopes << expr.Scope{name, 'stream'}
		for v in [
			expr.Variable{'${name}.T', t},
			expr.Variable{'${name}.P', pressure},
			expr.Variable{'${name}.F', flow},
			expr.Variable{'${name}.h', enthalpy},
			expr.Variable{'${name}.vf', quantity.Dim{}},
		] {
			variables << v
		}
		for m in [Measure.t, .p, .f, .h, .vf] {
			scalar << Slot{
				stream:  name
				measure: m
			}
		}
		families << expr.Family{'${name}.n', flow, members, keys}
		families << expr.Family{'${name}.y', quantity.Dim{}, members, keys}
	}
	for i, p in f.units {
		u := p.unit
		name := u.name
		if k := scope_of[name] {
			scopes[k] = expr.Scope{name, 'stream and unit'}
		} else {
			scope_of[name] = scopes.len
			scopes << expr.Scope{name, 'unit'}
		}
		if u is Energies {
			for e in u.energy_ports() {
				variables << expr.Variable{'${name}.${e}', power}
				scalar << Slot{
					unit:    i
					measure: .energy
					energy:  e
				}
			}
		}
	}
	for i, p in f.units {
		u, name := p.unit, p.unit.name
		if u is Holds {
			vessel := u.holdup() or { continue }
			mut own := [amount_measure]
			if !vessel.full {
				own << level_measure
			}
			if name !in streams {
				own << held_t_measure
				own << held_p_measure
			}
			for x in own {
				variables << expr.Variable{'${name}.${x.name}', x.dim}
				scalar << Slot{
					unit:    i
					measure: x.measure
				}
			}
		}
	}
	mut slots := scalar.clone()
	for fam in families {
		measure := if fam.name.ends_with('.n') { Measure.n } else { Measure.y }
		stream := fam.name.all_before_last('.')
		for c in 0 .. components.len {
			slots << Slot{
				stream:    stream
				measure:   measure
				component: c
			}
		}
		for x in spreads {
			slots << Slot{
				stream:    stream
				measure:   measure
				component: x.first
				cuts:      x.mole.len
			}
		}
	}
	return Variables{
		context: expr.Context{
			variables: variables
			families:  families
			scopes:    scopes
		}
		slots:   slots
	}
}

// HeldMeasure is one of a vessel's own variables.
struct HeldMeasure {
	name    string
	dim     quantity.Dim
	measure Measure
}

const held_measures = [Measure.held_t, .held_p, .level, .amount]
const held_t_measure = HeldMeasure{'T', quantity.Dimension.temperature.dim(), .held_t}
const held_p_measure = HeldMeasure{'P', quantity.Dimension.pressure.dim(), .held_p}
const level_measure = HeldMeasure{'level', quantity.Dim{}, .level}
const amount_measure = HeldMeasure{'amount', amount_dim, .amount}

// stream_names is every stream once: the feeds, then each unit's outlets,
// unit by unit, as a report lists them.
pub fn (f Flowsheet) stream_names() []string {
	mut out := []string{}
	mut seen := map[string]bool{}
	for feed in f.feeds {
		out << feed.name
		seen[feed.name] = true
	}
	for p in f.units {
		for name in p.outlets {
			if name != '' && name !in seen {
				out << name
				seen[name] = true
			}
		}
	}
	return out
}

// member_names are the components as expressions name them (M8's D3, as
// kinetics.rate_context has them): each by its formula where no other
// component shares it, else by the file's name; and each answering to the
// file's name, its compound's name, CAS number, aliases and that formula.
pub fn member_names(names []string, species []kinetics.Species) ([]string, map[string]int) {
	mut hill := map[string]int{}
	for s in species {
		if f := s.formula {
			hill[f.str()]++
		}
	}
	mut members := []string{}
	mut keys := map[string]int{}
	for i, name in names {
		mut member := name
		mut all := [name]
		if i < species.len {
			s := species[i]
			all << s.name
			all << s.cas
			all << s.aliases
			if f := s.formula {
				if hill[f.str()] == 1 {
					member = f.str()
					all << member
				}
			}
		}
		members << member
		for k in all {
			if k != '' && k !in keys {
				keys[k] = i
			}
		}
	}
	return members, keys
}

// values are each slot's value in a solution, NaN where there's none, with
// why.
pub fn (v Variables) values(sol Solution) ([]f64, []string) {
	return v.fill(sol.streams, sol.units)
}

// fill is each slot's value from these streams and units' last results.
fn (v Variables) fill(streams map[string]Stream, runs []UnitResult) ([]f64, []string) {
	mut x := []f64{len: v.slots.len}
	mut why := []string{len: v.slots.len}
	for k, s in v.slots {
		x[k], why[k] = slot_value(s, streams, runs)
	}
	return x, why
}

fn slot_value(s Slot, streams map[string]Stream, runs []UnitResult) (f64, string) {
	if s.measure == .energy {
		r := runs[s.unit] or { return math.nan(), 'it was not calculated' }
		for e in r.energy {
			if e.name == s.energy {
				return e.rate, ''
			}
		}
		return math.nan(), "it wasn't calculated, or reported no ${s.energy}"
	}
	if s.measure in held_measures {
		r := runs[s.unit] or { return math.nan(), 'it was not calculated' }
		return held_value(s.measure, r)
	}
	st := streams[s.stream] or { return math.nan(), '${s.stream} was not calculated' }
	return match s.measure {
		.t {
			st.t, ''
		}
		.p {
			st.p, ''
		}
		.f {
			st.total(), ''
		}
		.h {
			st.h, ''
		}
		.vf {
			st.beta, ''
		}
		.n {
			s.flow(st.flows), ''
		}
		.y {
			total := st.total()
			if total > 0.0 {
				s.flow(st.flows) / total, ''
			} else {
				math.nan(), '${s.stream} has no flow'
			}
		}
		else {
			math.nan(), ''
		}
	}
}

// held_value is one of a vessel's own variables: in a run what it holds, and in a
// steady solution its outlets' T and P, which are its own.
fn held_value(measure Measure, r UnitResult) (f64, string) {
	if v := r.vessel {
		x := match measure {
			.held_t { v.t }
			.held_p { v.p }
			.level { v.level }
			else { v.amount }
		}
		return x, ''
	}
	if measure in [.level, .amount] {
		return math.nan(), 'only a run through time has it'
	}
	out := r.outlets[0] or { return math.nan(), 'it was not calculated' }
	return if measure == .held_t { out.t } else { out.p }, ''
}

// expression reads an expression over the file's flowsheet (M8's D3): a
// spec's side, a study's output.
pub fn (l Loaded) expression(text string) !expr.Expr {
	return expr.parse(l.variables.context, &no_definitions, text)
}

// value is an expression's value in a solution, or why it has none (M8's
// D9): never ±∞ or NaN.
pub fn (l Loaded) value(e expr.Expr, sol Solution) !f64 {
	x, why := l.variables.values(sol)
	return e.value(&no_definitions, x, why)
}

const no_definitions = expr.Definitions{}
