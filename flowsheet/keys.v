module flowsheet

import quantity
import transport

// The keys a unit type reads (M14 step 3): the editor's completion offers
// them. A maker is a function, which says nothing of its keys but by
// reading them, so it's run on a probe: a Section with no table whose
// readers note each key they're asked for and answer a stand-in. A maker
// asks for one of a choice's keys at a time, and for an optional key only
// if it's there, so it's run once for each choice it picks and both with
// every optional key there and with none.

// Probe is a section's probe mode: on, which of a choice's keys one_of picks,
// and which keys has says are there (full paths).
pub struct Probe {
pub:
	on      bool
	pick    int
	present []string
}

// UnitKey is a key a unit type reads, with what it's read as, its
// dimension where it has one, the keys it's one of, if any, and a choice's
// words.
pub struct UnitKey {
pub:
	key    string
	kind   ReadAs
	dim    ?quantity.Dim
	named  ?quantity.Dimension
	one_of []string
	words  []string
}

// probe_runs bounds a probe's runs: a maker with every optional key a
// branch of its own takes a few dozen.
const probe_runs = 400

// unit_keys are the keys a unit type's maker reads, in the order it first
// reads them, its ports among them (in and out, or each port by name).
// context is the file's, for a maker that needs its format, species or
// reactions; format is set to the newest if it's 0. The maker runs first
// with no optional key there; each optional key it asks about is then there
// in a run of its own, with those that led to it, and each run takes each
// of a choice's keys in turn.
pub fn unit_keys(kind string, makers map[string]Maker, context Context) []UnitKey {
	mut all := built_in_makers()
	for k, m in makers {
		all[k] = m
	}
	maker := all[kind] or { return [] }
	ctx := Context{
		...context
		format:    if context.format == 0 { file_formats.last() } else { context.format }
		transport: context.transport or { transport.Mixture{} }
	}
	names := if ctx.records.len > 0 { ctx.records.map(it.name) } else { ['a', 'b'] }
	mut reads := &Reads{}
	mut ports := []string{}
	mut queue := [[]string{}]
	mut tried := map[string]bool{}
	tried[''] = true
	mut runs := 0
	for q := 0; q < queue.len && runs < probe_runs; q++ {
		present := queue[q]
		mut pick := 0
		for {
			mut s := Section{
				path:       'unit.x'
				name:       'x'
				components: names
				context:    ctx
				reads:      reads
				lacks:      &Lacks{}
				probe:      Probe{
					on:      true
					pick:    pick
					present: present
				}
			}
			runs++
			if u := maker(mut s) {
				for p in u.inlet_ports() {
					if p !in ports {
						ports << p
					}
				}
				for p in u.outlet_ports() {
					if p !in ports {
						ports << p
					}
				}
			}
			pick++
			widest := reads.one_of.map(it.len)
			if pick >= (if widest.len > 0 { arrays_max(widest) } else { 1 }) || runs >= probe_runs {
				break
			}
		}
		for k in reads.asked {
			if k in present {
				continue
			}
			mut next := present.clone()
			next << k
			next.sort()
			id := next.join('|')
			if id !in tried {
				tried[id] = true
				queue << next
			}
		}
	}
	mut groups := map[string][]string{}
	for g in reads.one_of {
		for k in g {
			groups[k] = g.map(it.all_after('unit.x.'))
		}
	}
	mut out := []UnitKey{}
	mut seen := map[string]bool{}
	for key in ['type', 'model'] {
		out << UnitKey{
			key:  key
			kind: .choice
		}
		seen[key] = true
	}
	for r in reads.list {
		if !r.key.starts_with('unit.x.') {
			continue
		}
		key := r.key.all_after('unit.x.')
		// A table's own keys are the table's, its first: specs[0].value is specs.
		top := key.all_before('.').all_before('[')
		if top in seen {
			continue
		}
		seen[top] = true
		out << UnitKey{
			key:    top
			kind:   if top == key { r.kind } else { ReadAs.table }
			dim:    if top == key { r.dim } else { none }
			named:  if top == key { r.named } else { none }
			one_of: groups[r.key] or { []string{} }
			words:  if top == key { r.words } else { []string{} }
		}
	}
	for key in ['in', 'out'] {
		if key !in seen {
			out << UnitKey{
				key:  key
				kind: .stream
			}
			seen[key] = true
		}
	}
	for p in ports {
		if p !in seen {
			out << UnitKey{
				key:  p
				kind: .stream
			}
			seen[p] = true
		}
	}
	return out
}

// unit_types are the unit types a file may name: the built-in ones and the
// makers'.
pub fn unit_types(makers map[string]Maker) []string {
	mut out := built_in_makers().keys()
	for k, _ in makers {
		if k !in out {
			out << k
		}
	}
	out.sort()
	return out
}

fn arrays_max(xs []int) int {
	mut m := xs[0]
	for x in xs {
		if x > m {
			m = x
		}
	}
	return m
}

// probe_value is a probe's stand-in for a quantity, in SI: one a maker
// takes, a temperature above any floor, a pressure of an atmosphere.
fn probe_value(d quantity.Dimension) f64 {
	return match d {
		.temperature { 300.0 }
		.pressure { 101325.0 }
		.fraction { 0.5 }
		else { 1.0 }
	}
}

// loop_keys are the keys a closed loop reads (read_loop): its stream, what goes round it as
// a feed gives its flows, and a first guess at T and P.
pub fn loop_keys() []UnitKey {
	mut out := [UnitKey{
		key:  'stream'
		kind: .stream
	}]
	out << stream_keys().filter(it.key !in ['H', 'vapour_fraction'])
	return out
}

// cut_keys are the keys a petroleum cut reads (read_cut).
pub fn cut_keys() []UnitKey {
	mut out := [
		UnitKey{
			key:   'boiling_point'
			kind:  .quantity
			dim:   quantity.Dimension.temperature.dim()
			named: quantity.Dimension.temperature
		},
	]
	out << density_keys()
	out << [
		UnitKey{
			key:  'molar_mass'
			kind: .expression
			dim:  molar_mass_dim
		},
		UnitKey{
			key:   'critical_temperature'
			kind:  .quantity
			dim:   quantity.Dimension.temperature.dim()
			named: quantity.Dimension.temperature
		},
		UnitKey{
			key:   'critical_pressure'
			kind:  .quantity
			dim:   quantity.Dimension.pressure.dim()
			named: quantity.Dimension.pressure
		},
		UnitKey{
			key:  'acentric_factor'
			kind: .number
		},
	]
	return out
}

// assay_keys are the keys a distillation curve reads (read_assay).
pub fn assay_keys() []UnitKey {
	mut out := [
		UnitKey{
			key:  'kind'
			kind: .choice
		},
		UnitKey{
			key:   'distilled'
			kind:  .quantity
			named: quantity.Dimension.fraction
		},
		UnitKey{
			key:   'temperatures'
			kind:  .quantity
			dim:   quantity.Dimension.temperature.dim()
			named: quantity.Dimension.temperature
		},
	]
	out << density_keys()
	out << UnitKey{
		key:  'cuts'
		kind: .number
	}
	return out
}

// density_keys are the two ways a cut's or a curve's density is given (read_density).
fn density_keys() []UnitKey {
	either := ['specific_gravity', 'api_gravity']
	return either.map(UnitKey{
		key:    it
		kind:   .number
		one_of: either
	})
}

// stream_keys are the keys a feed or an estimate reads (read_stream): its
// flows by one of four bases, a total flow with fractions, and two of T, P,
// H and vapour_fraction.
pub fn stream_keys() []UnitKey {
	bases := ['mole_fractions', 'mass_fractions', 'molar_flows', 'mass_flows']
	return [
		UnitKey{
			key:    'molar_flows'
			kind:   .by_species
			dim:    quantity.Dimension.molar_flow.dim()
			named:  quantity.Dimension.molar_flow
			one_of: bases
		},
		UnitKey{
			key:    'mass_flows'
			kind:   .by_species
			dim:    quantity.Dimension.mass_flow.dim()
			named:  quantity.Dimension.mass_flow
			one_of: bases
		},
		UnitKey{
			key:    'mole_fractions'
			kind:   .by_species
			named:  quantity.Dimension.fraction
			one_of: bases
		},
		UnitKey{
			key:    'mass_fractions'
			kind:   .by_species
			named:  quantity.Dimension.fraction
			one_of: bases
		},
		UnitKey{
			key:   'flow'
			kind:  .quantity
			dim:   quantity.Dimension.molar_flow.dim()
			named: quantity.Dimension.molar_flow
		},
		UnitKey{
			key:   'T'
			kind:  .quantity
			dim:   quantity.Dimension.temperature.dim()
			named: quantity.Dimension.temperature
		},
		UnitKey{
			key:   'P'
			kind:  .quantity
			dim:   quantity.Dimension.pressure.dim()
			named: quantity.Dimension.pressure
		},
		UnitKey{
			key:   'H'
			kind:  .quantity
			dim:   quantity.Dimension.molar_enthalpy.dim()
			named: quantity.Dimension.molar_enthalpy
		},
		UnitKey{
			key:   'vapour_fraction'
			kind:  .quantity
			named: quantity.Dimension.fraction
		},
	]
}
