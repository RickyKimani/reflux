module flowsheet

import flash
import kinetics
import math
import numeric
import quantity
import thermo

// Classes are units written in another language (M10b's D8): a file's
// `type = "python"` unit names one by its class, and run hands it the
// inlets and takes back its outlets. The C API's are Python's, called
// through a C function pointer (capi/units.v); a test's may be V's. One is
// shared by every thread a solve or a study runs on.
pub interface Classes {
	// names are the classes registered, which a file's units may name.
	names() []string
	// run calls a class's calculate for one of its units. An error is the
	// unit's failure, with the reason the class gave (a traceback, say).
	run(class string, call ExternalCall) !ExternalAnswer
}

// ExternalCall is what a unit written elsewhere is given: its name, the
// fluid, its inlets in the order of its ports, its parameters from the
// file, in SI, and its outlet ports, an outlet for each.
pub struct ExternalCall {
pub:
	unit   string
	fluid  thermo.Fluid
	inlets []Stream
	names  []string
	values []f64
	ports  []string
}

// OutletSpec is how an outlet's state is given (D8).
pub enum OutletSpec {
	pt // T (K) and P (Pa)
	ph // P (Pa) and molar H (J/mol), H on the fluid's basis
}

// ExternalOutlet is one outlet as a unit written elsewhere gives it: its
// molar flows and two values of its state, a and b in reflux_flash's order,
// T and P, or P and H.
pub struct ExternalOutlet {
pub:
	flows []f64
	spec  OutletSpec
	a     f64
	b     f64
}

// ExternalAnswer is a unit's work: its outlets, in the order of its ports;
// the heat into it, W, NaN for the energy balance's (D8 as amended); and
// what its results should be read with.
pub struct ExternalAnswer {
pub:
	outlets  []ExternalOutlet
	duty     f64 = math.nan()
	warnings []string
}

// ExternalUnit is a `python` unit (format 7, M10b's D8): its class's
// calculate, whose outlets are checked and flashed here. A unit that reacts
// is checked on its elements (M9), as a reactor is; any other on its
// components.
pub struct ExternalUnit {
pub:
	name   string
	class  string
	n_in   int
	n_out  int
	reacts bool
	// The parameters the file gives it, by name, in SI.
	names  []string
	values []f64
	// What it conserves if it reacts: a row per element (kinetics').
	rows    [][]f64
	classes Classes
}

// inlet_ports is in, or in1 to inN.
pub fn (u ExternalUnit) inlet_ports() []string {
	return ports_of('in', u.n_in)
}

// outlet_ports is out, or out1 to outN.
pub fn (u ExternalUnit) outlet_ports() []string {
	return ports_of('out', u.n_out)
}

fn ports_of(key string, n int) []string {
	if n == 1 {
		return [key]
	}
	return []string{len: n, init: '${key}${index + 1}'}
}

// energy_ports names its heat, for an expression (M8's D3).
pub fn (u ExternalUnit) energy_ports() []string {
	return ['duty']
}

// calculate runs the class, then flashes each outlet it gives (D8): on an
// inlet's composition where its flows are that inlet's, bit for bit, as
// the built-in units flash theirs, else on its flows normalised, and an
// empty outlet on the first inlet's. The solver checks the balances.
pub fn (u ExternalUnit) calculate(fl thermo.Fluid, inlets []Stream) !Outcome {
	check_inlets(u.name, fl, inlets, u.n_in)!
	ports := u.outlet_ports()
	ans := u.classes.run(u.class, u.call(fl, inlets)) or { return unit_failed(u.name, err.msg()) }
	if ans.outlets.len != u.n_out {
		return unit_failed(u.name, 'its calculate gave ${ans.outlets.len} outlets, for ${u.n_out}')
	}
	names := fl.model.components().map(it.name)
	mut outlets := []Stream{cap: u.n_out}
	for k, o in ans.outlets {
		outlets << u.outlet(fl, names, inlets, ports[k], o)!
	}
	if !math.is_nan(ans.duty) && !math.is_finite(ans.duty) {
		return unit_failed(u.name, 'its duty is ${quantity.said(ans.duty, .power)}')
	}
	rate := if math.is_nan(ans.duty) { balance(inlets, outlets) } else { ans.duty }
	return Outcome{
		outlets:   outlets
		energy:    [EnergyStream{'duty', rate}]
		conserved: if u.reacts { u.rows } else { [][]f64{} }
		warnings:  ans.warnings
	}
}

// outlet checks an outlet's numbers and flashes it.
fn (u ExternalUnit) outlet(fl thermo.Fluid, names []string, inlets []Stream, port string, o ExternalOutlet) !Stream {
	if o.flows.len != names.len {
		return unit_failed(u.name, 'outlet ${port} has ${o.flows.len} flows, for ${names.len} components')
	}
	for i, f in o.flows {
		if !(f >= 0.0) || !math.is_finite(f) {
			return unit_failed(u.name, "outlet ${port}'s flow of ${names[i]} is ${quantity.said(f, .molar_flow)}")
		}
	}
	t, p, h := match o.spec {
		.pt { o.a, o.b, 0.0 }
		.ph { math.nan(), o.a, o.b }
	}
	if o.spec == .pt && (!(t > 0.0) || !math.is_finite(t)) {
		return unit_failed(u.name, "outlet ${port}'s T is ${quantity.said(t, .temperature)}")
	}
	if !(p > 0.0) || !math.is_finite(p) {
		return unit_failed(u.name, "outlet ${port}'s P is ${quantity.said(p, .pressure)}")
	}
	if !math.is_finite(h) {
		return unit_failed(u.name, "outlet ${port}'s H is ${quantity.said(h, .molar_enthalpy)}")
	}
	// The composition to flash on (D8 as amended).
	mut like := inlets[0]
	mut z := []f64{}
	for s in inlets {
		if s.flows == o.flows {
			like, z = s, s.result.z
			break
		}
	}
	if z.len == 0 {
		total := numeric.sum(o.flows)
		z = if total > 0.0 { o.flows.map(it / total) } else { inlets[0].result.z }
	}
	r := flash_outlet(fl, o.spec, t, p, h, z, like.t) or { return flash_failed(u.name, err) }
	return of_flash(fl, o.flows, r)
}

// flash_outlet is an outlet's flash, as the heater's: PT, or PH from the
// inlet's T.
fn flash_outlet(fl thermo.Fluid, spec OutletSpec, t f64, p f64, h f64, z []f64, estimate f64) !flash.FlashResult {
	return match spec {
		.pt { flash.pt(fl.model, t, p, z)! }
		.ph { flash.ph(fl, p, h, z, estimate: estimate)! }
	}
}

// balance is the heat the energy balance closes on: a heater's form,
// F·(H_out − H_in), for an outlet with its one inlet's flows, so that such
// a unit's duty is a heater's to the bit, else ΣF·H out less ΣF·H in.
fn balance(inlets []Stream, outlets []Stream) f64 {
	if inlets.len == 1 && outlets.len == 1 && inlets[0].flows == outlets[0].flows {
		return inlets[0].total() * (outlets[0].h - inlets[0].h)
	}
	mut rate := 0.0
	for s in outlets {
		rate += s.total() * s.h
	}
	for s in inlets {
		rate -= s.total() * s.h
	}
	return rate
}

fn unit_failed(unit string, reason string) IError {
	return FlowsheetError{
		kind:   .unit_failed
		unit:   unit
		reason: reason
	}
}

// NoClasses are the classes where no Python loaded the file: none.
struct NoClasses {}

fn (n NoClasses) names() []string {
	return []
}

fn (n NoClasses) run(class string, _ ExternalCall) !ExternalAnswer {
	return error('only Python can run ${class}')
}

// make_python reads a `python` unit (format 7): its class, registered by
// the Python package that loads the file, its inlets and outlets, whether
// it reacts, and its parameters, each a number or a quantity of any
// dimension, in SI to its class and an input a study may vary.
fn make_python(mut s Section) !Unit {
	if s.context.format < 7 {
		return s.fail('type', 'a python unit needs format 7 (M10b), and this file is format ${s.context.format}',
			[])
	}
	n_in := s.inlets(1)!.len
	n_out := s.outlets(1)!.len
	if n_in == 0 || n_out == 0 {
		return s.fail(if n_in == 0 { 'in' } else { 'out' }, 'a python unit needs an inlet and an outlet',
			[])
	}
	classes := s.context.classes or {
		// Placed and joined where there's no Python (M14, the owner's review
		// of 2026-12-23), for Python to solve.
		if !s.lacks.off {
			class := s.text('class')!
			if !s.lacks_key('class') {
				s.lack('class', "only Python can solve it: ${class} is a Python class, which this program can't run")
			}
			return external_unit(mut s, class, n_in, n_out, NoClasses{})!
		}
		return s.fail('type', "a python unit's class is Python's: reflux's Python package loads such a file, with the class registered, and the command line can't",
			[])
	}
	class := s.text('class')!
	known := classes.names()
	if class !in known && !s.lacks_key('class') {
		have := match known.len {
			0 { 'none is' }
			1 { '${known[0]} is' }
			else { '${known.join(', ')} are' }
		}
		return s.fail('class', 'no class ${class} is registered: ${have}', quantity.closest(class,
			known))
	}
	return external_unit(mut s, class, n_in, n_out, classes)!
}

// external_unit reads the rest of a python unit: whether it reacts, and its
// parameters.
fn external_unit(mut s Section, class string, n_in int, n_out int, classes Classes) !Unit {
	reacts := if s.has('reacts') { s.boolean('reacts')! } else { false }
	mut names := []string{}
	mut values := []f64{}
	if s.has('parameters') {
		mut ps := s.child('parameters')!
		for key in ps.table.keys() {
			names << key
			values << ps.any_quantity(key)!
		}
	}
	return ExternalUnit{
		name:    s.name
		class:   class
		n_in:    n_in
		n_out:   n_out
		reacts:  reacts
		names:   names
		values:  values
		rows:    if reacts { kinetics.element_rows(s.context.species) } else { [][]f64{} }
		classes: classes
	}
}
