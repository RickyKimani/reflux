module reactors

import chem
import flash
import flowsheet
import kinetics
import math
import numeric
import quantity
import thermo

// The yield reactor (M16's D15): what comes out is measured, not worked out. A cracker's
// or a coker's products are known by what they weigh for each kilogram fed, and nobody
// knows the reactions. So mass is what it keeps. Measured yields never balance to the
// atom, and a petroleum cut has no atoms to count, so what each element is out by is
// said, and nothing is refused for it.

// YieldReactor makes each product by its yield, a mass per mass of everything fed, or of
// one reactant, the rest of the feed passing through. Its outlet is in as many phases as
// it comes to, since no rate needs to know which.
pub struct YieldReactor {
pub:
	name    string
	species []kinetics.Species
	yields  []f64 // each component's, adding up to 1
	rest    int   // the component that takes what the others leave, -1 for none
	of      []int // the reactant, a curve's every cut: none for the whole feed
	// conversion is how much of the reactant is used, which its yields are then of: none
	// where they're of all of it, what's left among them.
	conversion ?f64
	thermal    Thermal
	t          f64 // K, if isothermal: 0 for the inlet's
	duty       f64 // W, for .duty
	drop       f64 // Pa
	// heat is what the reaction takes in, J for each kg the yields are of, at 298.15 K as
	// ideal gases: none where every component's heat of formation says it.
	heat ?f64
}

// YieldParams are a yield reactor's specification.
@[params]
pub struct YieldParams {
pub:
	species    []kinetics.Species @[required]
	yields     []f64              @[required]
	rest       int = -1
	of         []int
	conversion ?f64
	thermal    Thermal
	t          f64
	duty       f64
	drop       f64
	heat       ?f64
}

// yields_tol is how far from 1 the yields may add up to, which no typing slip can reach.
// They're then taken over their sum, so that mass is kept to rounding.
const yields_tol = 1e-9

// yields_short is why these yields don't make a whole, if they don't.
fn yields_short(yields []f64, rest int) ?string {
	sum := numeric.sum(yields)
	said := '${quantity.figures(100.0 * sum, 8)} %'
	if rest >= 0 {
		return if sum <= 1.0 + yields_tol {
			none
		} else {
			'its yields add up to ${said}, which leaves nothing to be the rest'
		}
	}
	return if math.abs(sum - 1.0) <= yields_tol {
		none
	} else {
		'its yields add up to ${said}, and they must to 100 %: or name one product as the rest'
	}
}

// new_yield_reactor is a yield reactor with its specification.
pub fn new_yield_reactor(name string, p YieldParams) !YieldReactor {
	check_thermal(name, p.thermal, p.t, p.duty, p.drop)!
	n := p.species.len
	if p.yields.len != n {
		return spec_error(name, 'got ${p.yields.len} yields for ${n} components')
	}
	for i, y in p.yields {
		if !(y >= 0.0) || !math.is_finite(y) {
			return spec_error(name, "${p.species[i].name}'s yield is ${quantity.figures(100.0 * y, 6)} %, below 0")
		}
	}
	if p.rest >= n || p.of.any(it < 0 || it >= n) {
		return spec_error(name, 'its rest or its reactant is none of its ${n} components')
	}
	if p.rest >= 0 && p.yields[p.rest] > 0.0 {
		return spec_error(name, '${p.species[p.rest].name} is the rest, so it has no yield of its own')
	}
	if why := yields_short(p.yields, p.rest) {
		return spec_error(name, why)
	}
	if x := p.conversion {
		if p.of.len == 0 {
			return spec_error(name, "a conversion is one reactant's: name it")
		}
		if !(x >= 0.0 && x <= 1.0) {
			return spec_error(name, 'its conversion is ${quantity.figures(100.0 * x, 6)} %, not from 0 to 100 %')
		}
		for i in p.of {
			if p.yields[i] > 0.0 || i == p.rest {
				return spec_error(name, "what's left of ${p.species[i].name} is what its conversion leaves, so it has no yield")
			}
		}
	}
	if q := p.heat {
		if !math.is_finite(q) {
			return spec_error(name, "its heat of reaction isn't a number")
		}
	}
	given := numeric.sum(p.yields)
	sum := if p.rest >= 0 && given < 1.0 { 1.0 } else { given }
	mut yields := p.yields.map(it / sum)
	if p.rest >= 0 {
		yields[p.rest] = math.max(1.0 - given, 0.0)
	}
	return YieldReactor{
		name:       name
		species:    p.species
		yields:     yields
		rest:       p.rest
		of:         p.of
		conversion: p.conversion
		thermal:    p.thermal
		t:          p.t
		duty:       p.duty
		drop:       p.drop
		heat:       p.heat
	}
}

// inlet_ports is in.
pub fn (y YieldReactor) inlet_ports() []string {
	return ['in']
}

// outlet_ports is out.
pub fn (y YieldReactor) outlet_ports() []string {
	return ['out']
}

// energy_ports are its duty, which an adiabatic reactor hasn't, and what puts right the
// heats of formation its streams have, where its heat of reaction is given instead.
pub fn (y YieldReactor) energy_ports() []string {
	mut out := energy_names(y.thermal)
	if y.heat != none {
		out << 'formation'
	}
	return out
}

// used is how much of each component's flow goes to make the products.
fn (y YieldReactor) used() []f64 {
	n := y.species.len
	x := y.conversion or { 1.0 }
	return if y.of.len == 0 {
		[]f64{len: n, init: 1.0}
	} else {
		[]f64{len: n, init: if index in y.of { x } else { 0.0 }}
	}
}

// calculate makes the outlet: what isn't used, and each product's yield of the mass that
// is.
pub fn (y YieldReactor) calculate(fl thermo.Fluid, inlets []flowsheet.Stream) !flowsheet.Outcome {
	nc := y.species.len
	if inlets.len != 1 || inlets[0].flows.len != nc || fl.model.components().len != nc {
		return spec_error(y.name, 'got ${inlets.len} inlets for 1 port, or not of ${nc} components')
	}
	inlet := inlets[0]
	p := pressure_out(y.name, inlet, y.drop)!
	mw := fl.model.components().map(it.mw)
	used := y.used()
	mut mass := 0.0
	for i, n in inlet.flows {
		mass += used[i] * n * mw[i]
	}
	mut flows := []f64{len: nc}
	mut made := []f64{len: nc}
	for i, n in inlet.flows {
		made[i] = y.yields[i] * mass
		flows[i] = n * (1.0 - used[i]) + made[i] / mw[i]
	}
	mut shift := 0.0 // W, what the streams' heats of formation have too little
	mut energy := []flowsheet.EnergyStream{}
	if q := y.heat {
		for i, n in inlet.flows {
			shift += (fl.ideal[i].dhf or { 0.0 }) * (flows[i] - n)
		}
		shift -= q * mass
	} else {
		for i, n in inlet.flows {
			if fl.ideal[i].dhf == none && math.abs(flows[i] - n) > 1e-12 * n {
				return spec_error(y.name, '${y.species[i].name} has no heat of formation, so what it takes to react it must be given: heat_of_reaction, J for each kg the yields are of')
			}
		}
	}
	given := enthalpy_flow(inlet) + shift + if y.thermal == .duty { y.duty } else { 0.0 }
	total := numeric.sum(flows)
	if !(total > 0.0) {
		return spec_error(y.name, 'nothing flows in')
	}
	outlet := if y.thermal == .isothermal {
		at_tp(y.name, fl, flows, if y.t > 0.0 { y.t } else { inlet.t }, p)!
	} else {
		flowsheet.feed_ph(fl, flows, p, given / total) or { return named(y.name, err) }
	}
	match y.thermal {
		.isothermal { energy << flowsheet.EnergyStream{'duty', enthalpy_flow(outlet) - given} }
		.duty { energy << flowsheet.EnergyStream{'duty', y.duty} }
		.adiabatic {}
	}
	if y.heat != none {
		energy << flowsheet.EnergyStream{'formation', shift}
	}
	elements, uncounted := y.elements(inlet.flows, flows)
	return flowsheet.Outcome{
		outlets:   [outlet]
		energy:    energy
		conserved: [mw.map(it * 1e3)]
		yields:    flowsheet.YieldResult{mass, made, elements, uncounted}
		warnings:  unbalanced(elements)
	}
}

// elements are each element's atoms in and out, or, where something that's made or used
// has no formula, what hasn't.
fn (y YieldReactor) elements(before []f64, after []f64) ([]flowsheet.ElementFlow, []int) {
	mut uncounted := []int{}
	mut into := map[int]f64{}
	mut out := map[int]f64{}
	for i, sp in y.species {
		f := sp.formula or {
			if math.abs(after[i] - before[i]) > 1e-12 * before[i] {
				uncounted << i
			}
			continue
		}
		for c in f.counts {
			into[c.z] += f64(c.n) * before[i]
			out[c.z] += f64(c.n) * after[i]
		}
	}
	if uncounted.len > 0 {
		return []flowsheet.ElementFlow{}, uncounted
	}
	mut zs := into.keys()
	zs.sort()
	mut flows := []flowsheet.ElementFlow{}
	for z in zs {
		if into[z] > 0.0 || out[z] > 0.0 {
			flows << flowsheet.ElementFlow{chem.symbol(z), into[z], out[z]}
		}
	}
	return flows, uncounted
}

// unbalanced_tol is how far out an element may be, of what comes in, and not be warned of.
const unbalanced_tol = 1e-6

// unbalanced says how far out each element is, if any is: one warning for them all.
fn unbalanced(elements []flowsheet.ElementFlow) []string {
	mut out := []string{}
	for e in elements {
		if e.into == 0.0 {
			out << '${e.symbol} comes out and none goes in'
			continue
		}
		off := e.out / e.into - 1.0
		if math.abs(off) > unbalanced_tol {
			out << '${quantity.figures(100.0 * math.abs(off), 3)} % ${if off > 0.0 {
				'more'
			} else {
				'less'
			}} ${e.symbol} comes out than goes in'
		}
	}
	return if out.len == 0 {
		[]string{}
	} else {
		['its yields keep the mass but not each element: ${out.join(', ')}']
	}
}

// make_yield reads a yield reactor (format 11): its yields by component, what they're of,
// and its heat.
fn make_yield(mut s flowsheet.Section) !flowsheet.Unit {
	if s.context.format < 11 {
		return s.fail('type', 'a yield reactor needs format 11 (M16), and this file is format ${s.context.format}',
			[])
	}
	species := s.context.species
	mut of := []int{}
	if s.has('reactant') {
		for one in s.stands_for(s.species('reactant')!) {
			of << species_index(species, s, 'reactant', one)!
		}
	}
	mut conversion := ?f64(none)
	if s.has('conversion') {
		if of.len == 0 && !s.lack('reactant', "a conversion is one reactant's: name it") {
			return s.fail('conversion', "a conversion is one reactant's: name it with reactant", [])
		}
		conversion = s.fraction('conversion')!
	}
	mut rest := -1
	if s.has('rest') {
		name := s.species('rest')!
		if s.stands_for(name).len > 1 {
			return s.fail('rest', "${name} is a curve's cuts, and the rest is one component", [])
		}
		rest = species_index(species, s, 'rest', name)!
	}
	yields := s.by_component('yields', .fraction)!
	heat_in := if s.has('heat_of_reaction') {
		?f64(s.measure('heat_of_reaction', quantity.dim(0, 2, -2, 0, 0, 0), 'a heat of reaction')!)
	} else {
		none
	}
	h := heat(mut s)!
	dp := drop(mut s)!
	if !s.lacks_any() {
		if why := yields_short(yields, rest) {
			// They're typed one at a time, so till they add up it's not finished.
			if !s.lack('yields', why) {
				return s.fail('yields', why, [])
			}
		}
	}
	if s.lacks_any() {
		mut ports := unfinished(s, h) as flowsheet.Unfinished
		if heat_in != none {
			ports = flowsheet.Unfinished{
				...ports
				energy: [...ports.energy, 'formation']
			}
		}
		return ports
	}
	return new_yield_reactor(s.name,
		species:    species
		yields:     yields
		rest:       rest
		of:         of
		conversion: conversion
		thermal:    h.thermal
		t:          h.t
		duty:       h.duty
		drop:       dp
		heat:       heat_in
	)!
}

// exact_inputs are every number its table may hold.
pub fn (y YieldReactor) exact_inputs() []string {
	return ['yields', 'conversion', 'heat_of_reaction', 'T', 'duty', 'pressure_drop']
}

// tangents is the yield reactor's: what it makes is linear in the flows, and its outlet
// is a flash at T, or at the enthalpy its balance gives it. A yield that moves alone
// moves the rest, or with none, every other: they're taken over their sum.
pub fn (y YieldReactor) tangents(at flowsheet.Moving) !flowsheet.UnitTangents {
	inlet, g, outlet := at.inlets[0], at.tangents[0], at.outcome.outlets[0]
	nc, m := inlet.flows.len, at.m
	mw := at.fl.model.components().map(it.mw)
	used := y.used()
	dx := at.input('conversion')
	mut mass := 0.0
	mut d_mass := []f64{len: m}
	for i, n in inlet.flows {
		mass += used[i] * n * mw[i]
		moves := if y.conversion != none && i in y.of { 1.0 } else { 0.0 }
		for j in 0 .. m {
			d_mass[j] += mw[i] * (used[i] * g.n[i * m + j] + moves * dx[j] * n)
		}
	}
	mut d_yields := [][]f64{cap: nc}
	mut sum := []f64{len: m}
	for i in 0 .. nc {
		d_yields << at.input('yields[${i}]').clone()
		for j in 0 .. m {
			sum[j] += d_yields[i][j]
		}
	}
	mut t := flowsheet.still(nc, m)
	mut d_shift := []f64{len: m}
	for i, n in inlet.flows {
		moves := if y.conversion != none && i in y.of { 1.0 } else { 0.0 }
		dhf := at.fl.ideal[i].dhf or { 0.0 }
		for j in 0 .. m {
			dy := if y.rest < 0 {
				d_yields[i][j] - y.yields[i] * sum[j]
			} else if i == y.rest {
				-sum[j]
			} else {
				d_yields[i][j]
			}
			d := g.n[i * m + j] * (1.0 - used[i]) - moves * dx[j] * n + (dy * mass +
				y.yields[i] * d_mass[j]) / mw[i]
			t.n[i * m + j] = d
			d_shift[j] += dhf * (d - g.n[i * m + j])
		}
	}
	if q := y.heat {
		for j, x in at.input('heat_of_reaction') {
			d_shift[j] -= q * d_mass[j] + x * mass
		}
	} else {
		d_shift = []f64{len: m}
	}
	for j, x in at.input('pressure_drop') {
		t.p[j] = g.p[j] - x
	}
	mut duty := at.input('duty').clone()
	mut energy := [][]f64{}
	mut notes := []string{}
	if y.thermal == .isothermal {
		d_t := if y.t > 0.0 {
			at.input('T').clone()
		} else {
			flowsheet.state_tangents(at.fl, inlet, g) or { return no_derivative(y.name, err) }.t
		}
		moved := outlet.result.tangents(at.fl, outlet.total(), [flash.Held.p, .t]!, flash.Moves{t.n, t.p, d_t}) or {
			return no_derivative(y.name, err)
		}
		t.h = moved.h()
		for j in 0 .. m {
			duty[j] = t.h[j] - g.h[j] - d_shift[j]
		}
		notes = at.edge(outlet.result, 'its outlet')
	} else {
		for j in 0 .. m {
			t.h[j] = g.h[j] + d_shift[j] + duty[j]
		}
	}
	if y.thermal != .adiabatic {
		energy << duty
	}
	if y.heat != none {
		energy << d_shift
	}
	return flowsheet.UnitTangents{
		outlets: [t]
		energy:  energy
		notes:   notes
	}
}
