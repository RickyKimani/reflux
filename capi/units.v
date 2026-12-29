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

// JacobianFn is reflux_jacobian_fn (M13's D15).
type JacobianFn = fn (context i64, unit &char, nc i32, n_in i32, inlets &f64, n_params i32, names &&char, params &f64, n_out i32, outlets &f64, specs &i32, duty f64, jacobian &f64, text &char, text_len i32) i32

// PyJacobians are the classes that have one, set after the load that registered them,
// and which units' have been held to their calculate. Every copy of the flowsheet's
// classes, a study's threads' too, shares it.
@[heap]
struct PyJacobians {
mut:
	f       JacobianFn = unsafe { nil }
	classes []string
	checks  &flowsheet.Checks = &flowsheet.Checks{}
}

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
	slopes   &PyJacobians = &PyJacobians{}
}

fn (c PyClasses) names() []string {
	return c.classes
}

// has_jacobian is whether a class gives its own derivatives.
fn (c PyClasses) has_jacobian(class string) bool {
	return class in c.slopes.classes
}

// checks are the units whose jacobian has been checked.
fn (c PyClasses) checks() &flowsheet.Checks {
	return c.slopes.checks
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
	nc := call.fluid.model.components().len
	inlets := inlet_rows(call)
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
	said := said_by(mut text, code, 'its calculate failed with code ${code}')!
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

// jacobian calls the class's jacobian through its callback, with what its calculate was
// given and what it gave. flowsheet.ExternalUnit checks what comes back.
fn (c PyClasses) jacobian(class string, call flowsheet.ExternalCall, ans flowsheet.ExternalAnswer) !flowsheet.ExternalJacobian {
	k := c.classes.index(class)
	if k < 0 || c.slopes.f == unsafe { nil } {
		return error('no class ${class} is registered')
	}
	nc := call.fluid.model.components().len
	inlets := inlet_rows(call)
	n_out := call.ports.len
	mut outlets := []f64{cap: (nc + 2) * n_out}
	mut specs := []i32{cap: n_out}
	for o in ans.outlets {
		outlets << o.flows
		outlets << [o.a, o.b]
		specs << if o.spec == .pt { i32(flash_pt) } else { i32(flash_ph) }
	}
	mut by := []f64{len: jacobian_values(nc, call.inlets.len, call.names.len, n_out), init: math.nan()}
	mut text := []u8{len: unit_text}
	unit := call.unit.clone()
	names := call.names.map(it.clone())
	pointers := names.map(&char(it.str))
	code := c.slopes.f(c.contexts[k], &char(unit.str), i32(nc), i32(call.inlets.len), inlets.data,
		i32(names.len), unsafe { &&char(pointers.data) }, call.values.data, i32(n_out),
		outlets.data, specs.data, ans.duty, by.data, &char(text.data), unit_text)
	said_by(mut text, code, 'it returned ${code}, with no reason')!
	return flowsheet.ExternalJacobian{by}
}

// jacobian_values is how many values a unit's jacobian has (reflux.h): a row for each
// outlet's molar flows and its state's two values, then the duty's, by a column for each
// inlet's molar flows, T, P and H, then each parameter's.
fn jacobian_values(nc int, n_in int, n_params int, n_out int) int {
	return (n_out * (nc + 2) + 1) * (n_in * (nc + 3) + n_params)
}

// said_by is the text a call wrote, its warnings, or its failure where it failed,
// silent where it gave no reason.
fn said_by(mut text []u8, code i32, silent string) !string {
	text[unit_text - 1] = 0
	said := unsafe { cstring_to_vstring(&char(text.data)) }
	if !utf8.validate_str(said) {
		return error("its text isn't UTF-8")
	}
	if code != 0 {
		return error(if said == '' { silent } else { said })
	}
	return said
}

// inlet_rows are a call's inlets, as reflux_unit_fn is given them.
fn inlet_rows(call flowsheet.ExternalCall) []f64 {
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
	return inlets
}

// reflux_flowsheet_jacobians says which of a flowsheet's classes give their own
// derivatives, and by what function.
@[export: 'reflux_flowsheet_jacobians']
pub fn reflux_flowsheet_jacobians(fs i64, jacobian_fn JacobianFn, classes &&char, n_classes i32, buf &char, buf_len i32) i32 {
	r := enter()
	defer {
		leave(r)
	}
	names := texts_in(classes, n_classes, 'classes') or { return failed(err, buf, buf_len) }
	if jacobian_fn == unsafe { nil } && names.len > 0 {
		return fail(bad_argument, buf, buf_len, 'jacobian_fn is NULL, with ${names.len} classes')
	}
	mut st := claim(fs) or { return failed(err, buf, buf_len) }
	defer {
		release(mut st)
	}
	for i, name in names {
		if name !in st.classes.classes {
			return fail(bad_argument, buf, buf_len, 'classes[${i}], ${name}, was not registered when flowsheet ${fs} was loaded')
		}
	}
	mut given := st.classes.slopes
	given.f = jacobian_fn
	given.classes = names.map(it.clone())
	given.checks = &flowsheet.Checks{}
	return ok
}
