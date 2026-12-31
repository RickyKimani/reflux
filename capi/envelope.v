module capi

// Phase envelopes, critical points and binary diagrams through the C API
// (M12 step 14, D16), each written as JSON into the caller's buffer, as
// reflux_fluid_setup writes its TOML: the shapes of `reflux envelope`'s
// report (docs/report-format.md) without the file's keys, so that one
// reader serves both.
import envelope
import json2
import math
import quantity

// The diagrams, as reflux.h numbers them.
const pxy = i32(0)
const txy = i32(1)

struct EnvelopeOut {
	points         []envelope.LinePoint
	criticals      []envelope.TP
	cricondenbar   ?envelope.TP @[json_null]
	cricondentherm ?envelope.TP @[json_null]
	ended          string
	complete       bool
}

struct CriticalOut {
	critical_points []envelope.CriticalPoint
}

struct DiagramOut {
	components []string
	kind       string
	at         f64
	branches   []envelope.DiagramBranch
	azeotropes []envelope.DiagramAzeotrope
	notes      []string
}

// composition_in reads the nc amounts z, as reflux_props reads a point's.
// envelope.envelope and critical_points normalise them themselves.
fn composition_in(z &f64, nc int) ![]f64 {
	if z == unsafe { nil } {
		return bad('z is NULL')
	}
	zs := []f64{len: nc, init: unsafe { z[index] }}
	check_z(zs) or { return bad(err.msg()) }
	return zs
}

// reflux_envelope writes the fluid's phase envelope at the amounts z.
@[export: 'reflux_envelope']
pub fn reflux_envelope(fluid i64, z &f64, beta f64, p_start f64, out &char, out_len i32, needed &i32, buf &char, buf_len i32) i32 {
	r := enter()
	defer {
		leave(r)
	}
	text := envelope_text(fluid, z, beta, p_start) or { return failed(err, buf, buf_len) }
	return write_text(text, out, out_len, needed, buf, buf_len)
}

fn envelope_text(fluid i64, z &f64, beta f64, p_start f64) !string {
	s := setup_of(fluid)!
	nc := s.records.len
	zs := composition_in(z, nc)!
	if !(beta >= 0.0 && beta <= 1.0) {
		return bad('beta is ${beta}: a vapour fraction, from 0 to 1')
	}
	if !math.is_finite(p_start) || p_start <= 0.0 {
		return bad('p_start is ${quantity.said(p_start, .pressure)}: a pressure must be finite and above 0')
	}
	mut keep := []int{}
	for i, x in zs {
		if x > 0.0 {
			keep << i
		}
	}
	if keep.len < 2 {
		return bad("z has one compound: its envelope is that compound's saturation line (reflux_psat)")
	}
	m := envelope.subset_of(s.fluid.model, keep)!
	env := envelope.envelope(m, keep.map(zs[it]), beta: beta, p_start: p_start)!
	return json2.encode(EnvelopeOut{
		points:         env.line_points(keep, nc)
		criticals:      env.crossings()
		cricondenbar:   envelope.tp(env.cricondenbar)
		cricondentherm: envelope.tp(env.cricondentherm)
		ended:          env.ended
		complete:       env.complete
	})
}

// reflux_critical_points writes the critical points of the amounts z, by
// Heidemann and Khalil's criteria on the fluid's F(T, V, n).
@[export: 'reflux_critical_points']
pub fn reflux_critical_points(fluid i64, z &f64, out &char, out_len i32, needed &i32, buf &char, buf_len i32) i32 {
	r := enter()
	defer {
		leave(r)
	}
	text := critical_text(fluid, z) or { return failed(err, buf, buf_len) }
	return write_text(text, out, out_len, needed, buf, buf_len)
}

fn critical_text(fluid i64, z &f64) !string {
	s := setup_of(fluid)!
	zs := composition_in(z, s.records.len)!
	if zs.any(it <= 0.0) {
		return bad("every amount in z must be above 0: a critical point is of the fluid's every compound")
	}
	helm := s.fluid.helmholtz() or {
		return error("critical points need F(T, V, n), and the fluid has none: ${err.msg()}; its envelope's critical points are where its K pass through 1 (reflux_envelope)")
	}
	return json2.encode(CriticalOut{envelope.critical_points_of(envelope.critical_points(helm,
		zs)!)})
}

// reflux_binary_diagram writes the P–x–y diagram of the fluid's compounds a
// and b at a temperature, or their T–x–y at a pressure, the others absent.
@[export: 'reflux_binary_diagram']
pub fn reflux_binary_diagram(fluid i64, a i32, b i32, kind i32, at f64, out &char, out_len i32, needed &i32, buf &char, buf_len i32) i32 {
	r := enter()
	defer {
		leave(r)
	}
	text := diagram_text(fluid, a, b, kind, at) or { return failed(err, buf, buf_len) }
	return write_text(text, out, out_len, needed, buf, buf_len)
}

fn diagram_text(fluid i64, a i32, b i32, kind i32, at f64) !string {
	s := setup_of(fluid)!
	nc := s.records.len
	for name, i in {
		'a': a
		'b': b
	} {
		if i < 0 || i >= nc {
			return bad('${name} is ${i}: the fluid has ${nc} compounds, from 0')
		}
	}
	if a == b {
		return bad('a and b are both ${a}: a binary is two compounds')
	}
	if kind !in [pxy, txy] {
		return bad('no kind ${kind}: REFLUX_PXY (0) or REFLUX_TXY (1)')
	}
	if !math.is_finite(at) || at <= 0.0 {
		return bad('at is ${at}: a ${if kind == pxy { 'temperature' } else { 'pressure' }} must be finite and above 0')
	}
	m := envelope.binary_of(s.fluid.model, int(a), int(b))!
	d := if kind == pxy { envelope.pxy(m, at)! } else { envelope.txy(m, at)! }
	names := [s.records[a].name, s.records[b].name]
	return json2.encode(DiagramOut{
		components: names
		kind:       if kind == pxy { 'pxy' } else { 'txy' }
		at:         at
		branches:   d.branches_of(names)
		azeotropes: d.azeotropes_of()
		notes:      d.notes
	})
}
