module reactors

import components
import flowsheet
import kinetics
import quantity

// The reactors' tables in a flowsheet file (D11), each a unit type with a
// maker, which the command line gives flowsheet.load (D1). Reactors need
// format 2, and every reactor but the Gibbs reactor the file's reactions;
// a reactor's `reactions` names those it runs, and a conversion reactor's
// `conversions` its steps in order. docs/flowsheet-format.md describes the
// keys.

// makers is the reactors' unit types.
pub fn makers() map[string]flowsheet.Maker {
	return {
		'conversion_reactor':  flowsheet.Maker(make_conversion)
		'yield_reactor':       make_yield
		'equilibrium_reactor': make_equilibrium
		'gibbs_reactor':       make_gibbs
		'cstr':                make_cstr
		'pfr':                 make_pfr
	}
}

const volume = quantity.dim(0, 3, 0, 0, 0, 0)
const length = quantity.dim(0, 1, 0, 0, 0, 0)
const density = quantity.dim(1, -3, 0, 0, 0, 0)

// format_2 refuses a reactor in a format-1 file.
fn format_2(s flowsheet.Section) ! {
	if s.context.format < 2 {
		return s.fail('type', 'a reactor needs format 2 (M9), and this file is format ${s.context.format}',
			[])
	}
}

// reactions_of is the file's reactions, which a reactor needs: none yet in
// a file that has none, for a reactor that may be unfinished, its key for
// them noted.
fn reactions_of(s flowsheet.Section, key string) !kinetics.Kinetics {
	return s.context.kinetics or {
		if s.lack(key, 'the file has no reactions yet: add one for it to run') {
			return kinetics.Kinetics{
				species: s.context.species
			}
		}
		return s.fail('type', "a reactor of this type needs the file's reactions, and it has none",
			[])
	}
}

// named_reactions is the reactions a reactor runs, by index: those its
// `reactions` names, or every one that keep allows.
fn named_reactions(mut s flowsheet.Section, k kinetics.Kinetics, keep ?[]int) ![]int {
	names := k.reactions.map(it.name)
	if !s.has('reactions') {
		all := []int{len: names.len, init: index}
		out := if allowed := keep { all.filter(it in allowed) } else { all }
		if out.len == 0
			&& !s.lack('reactions', "none of the file's reactions can run here: it needs one with a rate") {
			return s.fail('', "none of the file's reactions can run here: name them with reactions",
				[])
		}
		return out
	}
	mut out := []int{}
	for name in s.strings('reactions')! {
		i := names.index(name)
		if i < 0 {
			return s.fail('reactions', 'no reaction ${name}', quantity.closest(name, names))
		}
		if i in out {
			return s.fail('reactions', '${name} is listed twice', [])
		}
		out << i
	}
	if out.len == 0 && !s.lack('reactions', 'it runs no reaction yet: choose one') {
		return s.fail('reactions', 'no reactions', [])
	}
	return out
}

// unfinished is a reactor with nothing to run yet: its name, its ports and
// its duty's name, once the rest of its table has been read.
fn unfinished(s flowsheet.Section, h Heat) flowsheet.Unit {
	return flowsheet.Unfinished{
		name:    s.name
		inlets:  ['in']
		outlets: ['out']
		energy:  energy_names(h.thermal)
	}
}

// Heat is a reactor's thermal mode, as its table gives it.
struct Heat {
	thermal Thermal
	t       f64
	duty    f64
}

// heat reads T, duty or adiabatic = true, at most one: with none, the
// reactor is isothermal at its inlet's T.
fn heat(mut s flowsheet.Section) !Heat {
	given := ['T', 'duty', 'adiabatic'].filter(s.has(it))
	if given.len > 1 {
		return s.fail(given[1], 'give only one of T, duty and adiabatic, not ${given.join(' and ')}',
			[])
	}
	if s.has('T') {
		return Heat{
			thermal: .isothermal
			t:       s.quantity('T', .temperature)!
		}
	}
	if s.has('duty') {
		return Heat{
			thermal: .duty
			duty:    s.quantity('duty', .power)!
		}
	}
	if s.has('adiabatic') {
		if !s.boolean('adiabatic')! && !s.lacks_key('adiabatic') {
			return s.fail('adiabatic', "leave adiabatic out for a reactor at its inlet's T", [])
		}
		return Heat{
			thermal: .adiabatic
		}
	}
	return Heat{}
}

// drop is a reactor's pressure drop, 0 if not given.
fn drop(mut s flowsheet.Section) !f64 {
	return if s.has('pressure_drop') {
		s.quantity('pressure_drop', .pressure_difference)!
	} else {
		0.0
	}
}

// species_index finds a species by any name it answers to, failing at the
// section's key.
fn species_index(species []kinetics.Species, s flowsheet.Section, key string, name string) !int {
	return kinetics.find(species, name) or { return s.fail(key, err.msg(), []) }
}

fn make_gibbs(mut s flowsheet.Section) !flowsheet.Unit {
	format_2(s)!
	h := heat(mut s)!
	mut inert := []int{}
	if s.has('inert') {
		names := s.strings('inert')!
		s.mark('inert', .species)
		for name in names {
			for one in s.stands_for(name) {
				inert << species_index(s.context.species, s, 'inert', one)!
			}
		}
	}
	// A petroleum cut would pass through as if it had been asked to.
	mut cuts := []string{}
	for i, r in s.context.records {
		name := s.listed_as(i)
		if r.is_cut() && i !in inert && name !in cuts {
			cuts << name
		}
	}
	if cuts.len > 0 {
		each := if cuts.len == 1 {
			'is a petroleum cut, with no formula'
		} else {
			'are petroleum cuts, with no formulas'
		}
		why := '${cuts.join(' and ')} ${each} to react by: list ${if cuts.len == 1 {
			'it'
		} else {
			'them'
		}} in inert to pass through unchanged'
		if !s.lack('inert', why) {
			return s.fail('inert', why, [])
		}
		for i, r in s.context.records {
			if r.is_cut() && i !in inert {
				inert << i
			}
		}
	}
	return new_gibbs(s.name,
		species: s.context.species
		inert:   inert
		thermal: h.thermal
		t:       h.t
		duty:    h.duty
		drop:    drop(mut s)!
	)!
}

fn make_equilibrium(mut s flowsheet.Section) !flowsheet.Unit {
	format_2(s)!
	k := reactions_of(s, 'reactions')!
	which := named_reactions(mut s, k, none)!
	h := heat(mut s)!
	dp := drop(mut s)!
	if which.len == 0 {
		return unfinished(s, h)
	}
	return new_equilibrium_reactor(s.name,
		species:   k.species
		reactions: which.map(k.reactions[it])
		thermal:   h.thermal
		t:         h.t
		duty:      h.duty
		drop:      dp
	)!
}

fn make_conversion(mut s flowsheet.Section) !flowsheet.Unit {
	format_2(s)!
	k := reactions_of(s, 'conversions')!
	names := k.reactions.map(it.name)
	mut steps := []Conversion{}
	mut listed := 0
	for mut t in s.tables('conversions')! {
		listed++
		name := t.word('reaction', names)!
		i := names.index(name)
		if i < 0 && !t.lacks_key('reaction') {
			return t.fail('reaction', 'no reaction ${name}', quantity.closest(name, names))
		}
		// A number, a fraction such as "27.4 %", or an expression in T such
		// as "0.85 - 0.0018*(T in degC)", with the file's definitions.
		e := t.expression('conversion', k.ctx, &k.defs, quantity.Dim{}, 'a conversion')!
		if what := beyond_t(e, &k.defs) {
			return t.fail('conversion', 'a conversion may depend on T alone, and this uses ${what}',
				[])
		}
		fixed := e.nodes.all(it.kind !in [.var, .member, .def])
		species := t.species('key')!
		// A step still short of something isn't run: the rest are.
		if t.lacks_any() {
			t.finish()!
			continue
		}
		steps << Conversion{
			reaction:   k.reactions[i]
			key:        species_index(k.species, t, 'key', species)!
			conversion: if fixed { e.eval(&k.defs, []f64{len: k.ctx.slots()}) } else { 0 }
			expression: if fixed { none } else { e }
		}
		t.finish()!
	}
	h := heat(mut s)!
	dp := drop(mut s)!
	if listed == 0 {
		s.lack('conversions', 'it runs no reaction yet: choose one')
	}
	if steps.len == 0 && s.lacks_any() {
		return unfinished(s, h)
	}
	return new_conversion_reactor(s.name,
		species: k.species
		steps:   steps
		thermal: h.thermal
		t:       h.t
		duty:    h.duty
		drop:    dp
		ctx:     k.ctx
		defs:    k.defs
	)!
}

fn make_cstr(mut s flowsheet.Section) !flowsheet.Unit {
	format_2(s)!
	k := reactions_of(s, 'reactions')!
	which := named_reactions(mut s, k, k.rated)!
	h := heat(mut s)!
	size := s.measure('volume', volume, "a reactor's volume")!
	loading := if s.has('catalyst_loading') {
		s.measure('catalyst_loading', density, "a catalyst's loading")!
	} else {
		0.0
	}
	dp := drop(mut s)!
	mut holds := ?flowsheet.Holdup(none)
	if s.context.format >= 10 {
		holds = s.full_vessel(size)!
	}
	if which.len == 0 {
		return unfinished(s, h)
	}
	return new_cstr(s.name,
		holds:     holds
		k:         k
		reactions: which
		volume:    size
		loading:   loading
		thermal:   h.thermal
		t:         h.t
		duty:      h.duty
		drop:      dp
	)!
}

// packed is whether a bed has what Ergun's equation needs of it, of the
// keys its table gives, noting each it lacks where the reactor may be
// unfinished. Where it may not, new_pfr refuses it.
fn packed(s flowsheet.Section, given []string) bool {
	mut whole := true
	for key in ['void_fraction', 'particle_diameter'] {
		if key !in given
			&& s.lack('catalyst.${key}', "${key} is missing, which Ergun's pressure drop needs") {
			whole = false
		}
	}
	return whole
}

fn make_pfr(mut s flowsheet.Section) !flowsheet.Unit {
	format_2(s)!
	k := reactions_of(s, 'reactions')!
	which := named_reactions(mut s, k, k.rated)!
	h := heat(mut s)!
	mut cat := Catalyst{}
	mut of_bed := []string{}
	if s.has('catalyst') {
		mut c := s.child('catalyst')!
		of_bed = ['void_fraction', 'particle_diameter'].filter(c.has(it))
		cat = Catalyst{
			loading:  c.measure('loading', density, "a catalyst's loading")!
			void:     if c.has('void_fraction') { c.fraction('void_fraction')! } else { 0.0 }
			diameter: if c.has('particle_diameter') {
				c.measure('particle_diameter', length, "a particle's diameter")!
			} else {
				0.0
			}
		}
		c.finish()!
	}
	mut mode := PressureDrop.no_drop
	mut given := 0.0
	mut visc := ?Viscosity(none)
	if s.has('pressure_drop') {
		if s.text('pressure_drop')! == 'ergun' {
			long := s.has('length')
			if !long && !s.lack('length', "length is missing, which Ergun's pressure drop needs") {
				return s.fail('pressure_drop', "Ergun's pressure drop needs the reactor's length",
					[])
			}
			// The bed's packing, which only Ergun's equation needs.
			bed := packed(s, of_bed)
			mode = if long && bed { PressureDrop.ergun } else { .no_drop }
			visc = components.wilke(s.context.records) or { return s.fail('pressure_drop', err.msg(), []) }
		} else {
			mode = .given
			given = s.quantity('pressure_drop', .pressure_difference)!
		}
	}
	integrator := if s.has('integrator') {
		match s.word('integrator', ['rodas4', 'dopri5'])! {
			'rodas4' { Integrator.rodas4 }
			'dopri5' { .dopri5 }
			else {
				return s.fail('integrator', 'no integrator ${s.text('integrator')!}: rodas4 or dopri5', quantity.closest(s.text('integrator')!, [
					'rodas4',
					'dopri5',
				]))
			}
		}
	} else {
		Integrator.rodas4
	}
	size := s.measure('volume', volume, "a reactor's volume")!
	long := if s.has('length') { s.measure('length', length, "a reactor's length")! } else { 0.0 }
	rtol := if s.has('rtol') { s.number('rtol')! } else { 1e-8 }
	if which.len == 0 || s.lacks_key('rtol') {
		return unfinished(s, h)
	}
	return new_pfr(s.name,
		k:             k
		reactions:     which
		volume:        size
		length:        long
		catalyst:      cat
		thermal:       h.thermal
		t:             h.t
		duty:          h.duty
		drop:          mode
		pressure_drop: given
		viscosity:     visc
		integrator:    integrator
		rtol:          rtol
	)!
}
