module capi

// Units written in Python (M10b's D8): a flowsheet's `python` units call
// back into the package through one C function, reflux.h's reflux_unit_fn,
// given at load with the classes it serves. The V side holds it in a struct
// with a method, never a closure (V never frees closures), and checks
// everything it gives back: an uncaught ctypes exception returns garbage
// (step 0), so nothing it writes is taken on trust.
import encoding.utf8
import flowsheet
import math

// UnitFn is reflux_unit_fn.
type UnitFn = fn (context i64, unit &char, nc i32, n_in i32, inlets &f64, n_params i32, names &&char, params &f64, n_out i32, outlets &f64, specs &i32, duty &f64, text &char, text_len i32) i32

// The room a unit's text has: its warnings, or its failure's traceback.
const unit_text = 1 << 14

// inlet_values is how many values an inlet's row has (reflux.h,
// REFLUX_INLET_VALUES): its molar flows, the whole's REFLUX_FLASH_VALUES,
// then each place's REFLUX_PHASE_VALUES and composition, as reflux_flash
// writes a point.
fn inlet_values(nc int) int {
	return nc + n_flash + n_places * (n_phase + nc)
}

// PyClasses are the classes one load registered: each a name and the
// context its calls carry, for the package to find its class by.
struct PyClasses {
	f        UnitFn = unsafe { nil }
	classes  []string
	contexts []i64
}

fn (c PyClasses) names() []string {
	return c.classes
}

// classes_of reads the classes a load registers: none without a callback,
// which the command line's refusal then speaks for.
fn classes_of(f UnitFn, names &&char, contexts &i64, n i32) !(PyClasses, bool) {
	if f == unsafe { nil } {
		if n != 0 {
			return bad('unit_fn is NULL, with ${n} classes')
		}
		return PyClasses{}, false
	}
	classes := texts_in(names, n, 'classes')!
	if n > 0 && contexts == unsafe { nil } {
		return bad('contexts is NULL')
	}
	for i, name in classes {
		if name == '' {
			return bad('classes[${i}] is empty')
		}
		if name in classes[..i] {
			return bad('classes[${i}], ${name}, is registered twice')
		}
	}
	return PyClasses{
		f:        f
		classes:  classes
		contexts: []i64{len: int(n), init: unsafe { contexts[index] }}
	}, true
}

// run calls the class's calculate through the callback, with each inlet's
// row and the unit's parameters, and reads its outlets back, each checked
// here for what only the C side can get wrong (a spec it doesn't know, its
// text) and by flowsheet.ExternalUnit for the rest.
fn (c PyClasses) run(class string, call flowsheet.ExternalCall) !flowsheet.ExternalAnswer {
	k := c.classes.index(class)
	if k < 0 || c.f == unsafe { nil } {
		return error('no class ${class} is registered')
	}
	fl := call.fluid
	nc := fl.model.components().len
	mut inlets := []f64{cap: inlet_values(nc) * call.inlets.len}
	for s in call.inlets {
		inlets << s.flows
		inlets << [s.beta, s.t, s.p, s.h, s.s, s.v]
		mut places := [][]f64{len: n_places, init: []f64{len: n_phase + nc, init: math.nan()}}
		for ph in s.result.phases {
			pr := fl.props(ph.state)
			mut values := [ph.fraction, ph.state.v, pr.h, pr.s]
			values << ph.state.n
			places[place(ph.label)] = values
		}
		for p in places {
			inlets << p
		}
	}
	n_out := call.ports.len
	mut outlets := []f64{len: (nc + 2) * n_out, init: math.nan()}
	mut specs := []i32{len: n_out, init: -1}
	mut duty := math.nan()
	mut text := []u8{len: unit_text}
	unit := call.unit.clone()
	names := call.names.map(it.clone())
	pointers := names.map(&char(it.str))
	code := c.f(c.contexts[k], &char(unit.str), i32(nc), i32(call.inlets.len), inlets.data,
		i32(names.len), unsafe { &&char(pointers.data) }, call.values.data, i32(n_out),
		outlets.data, specs.data, &duty, &char(text.data), unit_text)
	text[unit_text - 1] = 0
	said := unsafe { cstring_to_vstring(&char(text.data)) }
	if !utf8.validate_str(said) {
		return error("its text isn't UTF-8")
	}
	if code != 0 {
		return error(if said == '' { 'its calculate failed with code ${code}' } else { said })
	}
	mut outs := []flowsheet.ExternalOutlet{cap: n_out}
	for j, port in call.ports {
		spec := match specs[j] {
			flash_pt { flowsheet.OutletSpec.pt }
			flash_ph { .ph }
			else {
				return error('outlet ${port} is given by spec ${specs[j]}: REFLUX_FLASH_PT (${flash_pt}) or REFLUX_FLASH_PH (${flash_ph})')
			}
		}
		base := j * (nc + 2)
		outs << flowsheet.ExternalOutlet{
			flows: outlets[base..base + nc].clone()
			spec:  spec
			a:     outlets[base + nc]
			b:     outlets[base + nc + 1]
		}
	}
	return flowsheet.ExternalAnswer{
		outlets:  outs
		duty:     duty
		warnings: if said == '' { []string{} } else { said.split('\n') }
	}
}
