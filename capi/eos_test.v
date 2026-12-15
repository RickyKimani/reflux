module capi

// M12's fluids, envelopes, critical points and binary diagrams through the
// C API (step 14): each the V API's, and every mistake refused with why.
import components
import envelope
import json2
import math
import thermo

const db_m12 = components.load_default() or { panic(err) }

fn c_text(buf []u8) string {
	return unsafe { cstring_to_vstring(&char(buf.data)) }
}

fn c_strs(xs []string) []&char {
	return xs.map(&char(it.str))
}

@[params]
struct EosArgs {
	equation i32      = lkp
	names    []string = ['methane', 'ethane', 'propane']
	alpha    i32
	kij      i32 = 1
	pair_a   []string
	pair_b   []string
	pair_k   []f64
}

fn eos_fluid(db i64, a EosArgs) (i32, i64, string) {
	names := c_strs(a.names)
	firsts := c_strs(a.pair_a)
	seconds := c_strs(a.pair_b)
	mut id := i64(0)
	mut reason := []u8{len: 1024}
	code := reflux_fluid_new(db, a.equation, unsafe { &&char(names.data) }, i32(names.len),
		a.alpha, a.kij, unsafe { &&char(firsts.data) }, unsafe { &&char(seconds.data) },
		unsafe { &f64(a.pair_k.data) }, i32(a.pair_k.len), &id, &char(reason.data), 1024)
	return code, id, c_text(reason)
}

@[params]
struct GeArgs {
	equation i32 = 2
	rule     i32 = 2
	liquid   i32
	names    []string = ['acetone', 'methanol', 'water']
	alpha    i32
	ideal    i32
	pair_a   []string
	pair_b   []string
	values   []string
	ws_a     []string
	ws_b     []string
	ws_k     []f64
}

fn ge_fluid(db i64, a GeArgs) (i32, i64, string) {
	names := c_strs(a.names)
	firsts := c_strs(a.pair_a)
	seconds := c_strs(a.pair_b)
	values := c_strs(a.values)
	wa := c_strs(a.ws_a)
	wb := c_strs(a.ws_b)
	mut id := i64(0)
	mut reason := []u8{len: 1024}
	code := reflux_fluid_ge_cubic(db, a.equation, a.rule, a.liquid, unsafe { &&char(names.data) },
		i32(names.len), a.alpha, a.ideal, unsafe { &&char(firsts.data) }, unsafe { &&char(seconds.data) },
		unsafe { &&char(values.data) }, i32(firsts.len), unsafe { &&char(wa.data) }, unsafe { &&char(wb.data) },
		unsafe { &f64(a.ws_k.data) }, i32(wa.len), &id, &char(reason.data), 1024)
	return code, id, c_text(reason)
}

// written calls a JSON-writing function as reflux.h says to: first for the
// room, then with it.
fn written(f fn (&char, i32, &i32, &char, i32) i32) !string {
	mut needed := i32(-1)
	mut reason := []u8{len: 1024}
	code := f(unsafe { nil }, 0, &needed, &char(reason.data), 1024)
	if code != too_small {
		return error('code ${code}: ${c_text(reason)}')
	}
	mut out := []u8{len: int(needed)}
	again := f(&char(out.data), needed, unsafe { nil }, &char(reason.data), 1024)
	if again != ok {
		return error('code ${again}: ${c_text(reason)}')
	}
	return c_text(out)
}

// refusal is a JSON-writing call's code and reason, when it fails.
fn refusal(f fn (&char, i32, &i32, &char, i32) i32) (i32, string) {
	mut out := []u8{len: 1 << 20}
	mut needed := i32(0)
	mut reason := []u8{len: 1024}
	code := f(&char(out.data), i32(out.len), &needed, &char(reason.data), 1024)
	return code, c_text(reason)
}

fn same_phase(a thermo.PhaseModel, b thermo.PhaseModel, t f64, p f64, z []f64) ! {
	for root in [thermo.Root.liquid, .vapor] {
		x := a.phase(t, p, z, root)!
		y := b.phase(t, p, z, root)!
		assert x.v == y.v && x.ln_phi == y.ln_phi, '${root}'
	}
}

// Each M12 equation through reflux_fluid_new is the database's: the same
// setup text, the same phases bit for bit; an override is a pair's k.
fn test_each_equation_is_the_v_apis() {
	mut db := i64(0)
	mut reason := []u8{len: 1024}
	assert reflux_database_open(&char(c''), unsafe { nil }, 0, &db, &char(reason.data),
		1024) == ok
	defer {
		remove(db) or {}
	}
	gas := ['74-82-8', '74-84-0', '74-98-6']
	wm := ['7732-18-5', '67-56-1']
	for c in [
		EosCase{EosArgs{}, db_m12.lkp(gas)!},
		EosCase{EosArgs{
			equation: lkp
			pair_a:   ['methane']
			pair_b:   ['Propane']
			pair_k:   [1.05]
		}, db_m12.lkp(gas,
			pairs: [components.EosPair{
				a: '74-82-8'
				b: '74-98-6'
				k: '1.05'
			}]
		)!},
		EosCase{EosArgs{
			equation: cpa
			names:    ['water', 'methanol']
		}, db_m12.cpa(wm)!},
		EosCase{EosArgs{
			equation: cpa
			names:    ['water', 'methanol']
			pair_a:   ['water']
			pair_b:   ['methanol']
			pair_k:   [-0.05]
		}, db_m12.cpa(wm,
			pairs: [components.EosPair{
				a: '7732-18-5'
				b: '67-56-1'
				k: '-0.05'
			}]
		)!},
		EosCase{EosArgs{
			equation: pcsaft
		}, db_m12.pcsaft(gas)!},
		EosCase{EosArgs{
			equation: psrk
			names:    ['acetone', 'water']
		}, db_m12.psrk(['67-64-1', '7732-18-5'])!},
	] {
		code, id, why := eos_fluid(db, c.args)
		assert code == ok, why
		defer {
			remove(id) or {}
		}
		s := setup_of(id)!
		got := s.built as components.EosSetup
		assert got.to_toml()! == c.want.to_toml()!
		assert got.equation == c.want.equation
		z := []f64{len: c.args.names.len, init: 1.0 / f64(c.args.names.len)}
		same_phase(s.fluid.model, c.want.fluid.model, 300.0, 1e6, z)!
	}
}

// A cubic with an EoS/Gᴱ rule through reflux_fluid_ge_cubic is the
// database's, every rule, a pair given and Wong–Sandler's kᵢⱼ.
fn test_a_ge_cubic_is_the_v_apis() {
	mut db := i64(0)
	mut reason := []u8{len: 1024}
	assert reflux_database_open(&char(c''), unsafe { nil }, 0, &db, &char(reason.data),
		1024) == ok
	defer {
		remove(db) or {}
	}
	amw := ['67-64-1', '67-56-1', '7732-18-5']
	for c in [
		GeCase{GeArgs{
			rule: 0
		}, db_m12.ge_cubic(.srk, .hv, amw)!},
		GeCase{GeArgs{
			rule: 1
		}, db_m12.ge_cubic(.srk, .mhv1, amw)!},
		GeCase{GeArgs{}, db_m12.ge_cubic(.srk, .mhv2, amw)!},
		GeCase{GeArgs{
			equation: 3
			rule:     3
			liquid:   1
			ws_a:     ['acetone']
			ws_b:     ['water']
			ws_k:     [0.25]
		}, db_m12.ge_cubic(.pr, .ws, amw,
			liquid: .uniquac
			ws:     [components.EosPair{
				a: '67-64-1'
				b: '7732-18-5'
				k: '0.25'
			}]
		)!},
		GeCase{GeArgs{
			pair_a: ['water']
			pair_b: ['acetone']
			values: ['1.2', '0.4', '0.3']
		}, db_m12.ge_cubic(.srk, .mhv2, amw,
			pairs: [
				components.PairOverride{
					a:     '7732-18-5'
					b:     '67-64-1'
					texts: ['1.2', '0.4', '0.3']
				},
			]
		)!},
		GeCase{GeArgs{
			equation: 3
			rule:     0
			liquid:   3
			alpha:    1
		}, db_m12.ge_cubic(.pr, .hv, amw, liquid: .unifac, alpha: .mathias_copeman)!},
	] {
		code, id, why := ge_fluid(db, c.args)
		assert code == ok, why
		defer {
			remove(id) or {}
		}
		s := setup_of(id)!
		got := s.built as components.EosSetup
		assert got.to_toml()! == c.want.to_toml()!
		assert got.mixing == c.want.mixing
		same_phase(s.fluid.model, c.want.fluid.model, 330.0, 1e5, [0.3, 0.3, 0.4])!
	}
}

// Every argument the builders can't take is refused before the database
// sees it, with why; nothing is made.
fn test_their_mistakes_are_refused() {
	mut db := i64(0)
	mut reason := []u8{len: 1024}
	assert reflux_database_open(&char(c''), unsafe { nil }, 0, &db, &char(reason.data),
		1024) == ok
	defer {
		remove(db) or {}
	}
	for c in [
		EosMistake{EosArgs{
			alpha: 1
		}, 'LKP has no α to choose: alpha is REFLUX_ALPHA_EQUATION (0), not 1'},
		EosMistake{EosArgs{
			equation: cpa
			kij:      0
		}, "kij is 0: CPA's pairs are its parameter file's, so kij is 1"},
		EosMistake{EosArgs{
			equation: psrk
			pair_a:   ['methane']
			pair_b:   ['ethane']
			pair_k:   [0.1]
		}, "PSRK's pairs are its groups', from its UNIFAC table: n_overrides is 0, not 1"},
		EosMistake{EosArgs{
			pair_a: ['methane']
			pair_b: ['ethane']
			pair_k: [math.nan()]
		}, 'pair_k[0] is nan'},
		EosMistake{EosArgs{
			pair_a: ['methane']
			pair_b: ['methane']
			pair_k: [1.0]
		}, 'override 0 pairs `methane` with itself'},
		EosMistake{EosArgs{
			pair_a: ['methane', 'ethane']
			pair_b: ['ethane', 'methane']
			pair_k: [1.0, 1.1]
		}, 'override 1 sets the pair `ethane`, `methane` again'},
		EosMistake{EosArgs{
			equation: 10
		}, 'no equation 10'},
		EosMistake{EosArgs{
			names: []
		}, 'a fluid needs at least one compound, and nc is 0'},
		EosMistake{EosArgs{
			names: ['methane', '74-82-8']
		}, '`74-82-8` is Methane (74-82-8), which is in the list already'},
	] {
		code, id, got := eos_fluid(db, c.args)
		assert code == bad_argument && id == 0, got
		assert got.starts_with(c.why), got
	}
	// What the database refuses after: a compound without parameters.
	code, _, got := eos_fluid(db, equation: pcsaft, names: ['benzaldehyde', 'methane'])
	assert code == data_error, got
	for c in [
		GeMistake{GeArgs{
			equation: 6
		}, 'no equation 6'},
		GeMistake{GeArgs{
			rule: 4
		}, 'no rule 4'},
		GeMistake{GeArgs{
			liquid: 6
		}, 'no liquid 6'},
		GeMistake{GeArgs{
			alpha: 1
		}, "ChemSep's Mathias–Copeman constants (mc-PR.lib) are fitted for PR, not SRK"},
		GeMistake{GeArgs{
			ideal: 2
		}, 'ideal is 2'},
		GeMistake{GeArgs{
			ws_a: ['acetone']
			ws_b: ['water']
			ws_k: [0.1]
		}, "kᵢⱼ pairs are Wong–Sandler's: n_ws is 0, not 1"},
		GeMistake{GeArgs{
			liquid: 3
			pair_a: ['acetone']
			pair_b: ['water']
			values: ['1', '1', '0.3']
		}, "UNIFAC's parameters are its groups'"},
		GeMistake{GeArgs{
			pair_a: ['acetone']
			pair_b: ['water']
			values: ['1', '1', '0.3 K']
		}, 'pair 0: alpha = 0.3 K'},
		GeMistake{GeArgs{
			rule: 3
			ws_a: ['acetone']
			ws_b: ['acetone']
			ws_k: [0.1]
		}, 'ws pair 0 pairs `acetone` with itself'},
		GeMistake{GeArgs{
			names: []
		}, 'a fluid needs at least one compound, and nc is 0'},
		GeMistake{GeArgs{
			pair_a: ['acetone']
			pair_b: ['acetone']
			values: ['1', '1', '0.3']
		}, 'pair 0 pairs `acetone` with itself'},
		GeMistake{GeArgs{
			pair_a: ['acetone', 'water']
			pair_b: ['water', 'acetone']
			values: ['1', '1', '0.3', '1', '1', '0.3']
		}, 'pair 1 gives `water` and `acetone` again'},
		GeMistake{GeArgs{
			rule: 3
			ws_a: ['acetone']
			ws_b: ['water']
			ws_k: [math.inf(1)]
		}, 'ws_k[0] is +inf'},
		GeMistake{GeArgs{
			rule: 3
			ws_a: ['acetone', 'water']
			ws_b: ['water', 'acetone']
			ws_k: [0.1, 0.2]
		}, 'ws pair 1 gives `water` and `acetone` again'},
	] {
		code2, id, g := ge_fluid(db, c.args)
		assert code2 == bad_argument && id == 0, g
		assert g.starts_with(c.why), g
	}
	// NULL where a count says there's something.
	names := c_strs(['methane', 'ethane'])
	firsts := c_strs(['methane'])
	seconds := c_strs(['ethane'])
	mut id := i64(0)
	mut buf := []u8{len: 1024}
	assert reflux_fluid_new(db, lkp, unsafe { &&char(names.data) }, 2, 0, 1, unsafe { &&char(firsts.data) },
		unsafe { &&char(seconds.data) }, unsafe { nil }, 1, &id, &char(buf.data), 1024) == bad_argument
	assert c_text(buf) == 'pair_k is NULL'
	ge_names := c_strs(['acetone', 'water'])
	wa := c_strs(['acetone'])
	wb := c_strs(['water'])
	none_text := []&char{}
	assert reflux_fluid_ge_cubic(db, 3, 3, 0, unsafe { &&char(ge_names.data) }, 2, 0, 0,
		unsafe { &&char(none_text.data) }, unsafe { &&char(none_text.data) }, unsafe { &&char(none_text.data) },
		0, unsafe { &&char(wa.data) }, unsafe { &&char(wb.data) }, unsafe { nil }, 1, &id,
		&char(buf.data), 1024) == bad_argument
	assert c_text(buf) == 'ws_k is NULL'
	assert reflux_fluid_ge_cubic(db, 3, 3, 0, unsafe { &&char(ge_names.data) }, 2, 0, 0,
		unsafe { &&char(none_text.data) }, unsafe { &&char(none_text.data) }, unsafe { &&char(none_text.data) },
		0, unsafe { &&char(none_text.data) }, unsafe { &&char(none_text.data) }, unsafe { nil },
		0, unsafe { nil }, &char(buf.data), 1024) == bad_argument
	assert c_text(buf) == 'fluid is NULL'
	// A pair NRTL's bank lacks: refused, or ideal by the caller's leave.
	c, _, g := ge_fluid(db, names: ['water', 'n-hexane'])
	assert c == data_error && g.contains("doesn't list"), g
	c2, id2, g2 := ge_fluid(db, names: ['water', 'n-hexane'], ideal: 1)
	assert c2 == ok, g2
	remove(id2) or {}
}

// reflux_envelope's points are envelope.envelope's on the fluid's model, a
// compound z lacks left out of the trace with its fractions 0; its JSON is
// docs/report-format.md's envelope object.
fn test_an_envelope_is_the_v_apis() {
	s := db_m12.lkp(['74-82-8', '74-84-0', '74-98-6'])!
	fl := add(fluid_item(s))
	defer {
		remove(fl) or {}
	}
	for z in [[0.8, 0.15, 0.05], [0.0, 0.7, 0.3]] {
		text := written(fn [fl, z] (o &char, l i32, n &i32, b &char, bl i32) i32 {
			return reflux_envelope(fl, unsafe { &f64(z.data) }, 1.0, 1e5, o, l, n, b, bl)
		})!
		keep := []int{len: 3, init: index}.filter(z[it] > 0.0)
		m := envelope.subset_of(s.fluid.model, keep)!
		want := envelope.envelope(m, keep.map(z[it]))!
		doc := json2.decode[json2.Any](text)!.as_map()
		assert doc.keys() == ['points', 'criticals', 'cricondenbar', 'cricondentherm', 'ended',
			'complete']
		points := doc['points']!.as_array()
		assert points.len == want.points.len && points.len > 20
		for i, p in points {
			pm := p.as_map()
			assert pm['t']!.f64() == want.points[i].t && pm['p']!.f64() == want.points[i].p
			fracs := pm['liquid']!.as_array().map(it.f64())
			assert fracs.len == 3
			for j in 0 .. 3 {
				if z[j] == 0.0 {
					assert fracs[j] == 0.0
				}
			}
		}
		assert doc['criticals']!.as_array().len == want.criticals.len
		bar := want.cricondenbar or { panic('no cricondenbar') }
		therm := want.cricondentherm or { panic('no cricondentherm') }
		got_bar := doc['cricondenbar']!.as_map()
		got_therm := doc['cricondentherm']!.as_map()
		assert got_bar['t']!.f64() == bar.t && got_bar['p']!.f64() == bar.p
		assert got_therm['t']!.f64() == therm.t && got_therm['p']!.f64() == therm.p
		assert doc['ended']!.str() == want.ended
		assert doc['complete']!.bool() == want.complete
	}
	// One that ends short of its start: LKP's methane and n-decane, whose
	// continuation stops where Lee and Kesler's fluids have no root.
	short := db_m12.lkp(['74-82-8', '124-18-5'])!
	sf := add(fluid_item(short))
	defer {
		remove(sf) or {}
	}
	half_half := [0.5, 0.5]
	stops := written(fn [sf, half_half] (o &char, l i32, n &i32, b &char, bl i32) i32 {
		return reflux_envelope(sf, unsafe { &f64(half_half.data) }, 1.0, 1e5, o, l, n, b, bl)
	})!
	w2 := envelope.envelope(short.fluid.model, half_half)!
	sd := json2.decode[json2.Any](stops)!.as_map()
	assert !w2.complete && sd['complete']!.bool() == false && sd['ended']!.str() == w2.ended
	// The vapour fraction and the start are the caller's.
	z := [0.8, 0.15, 0.05]
	half := written(fn [fl, z] (o &char, l i32, n &i32, b &char, bl i32) i32 {
		return reflux_envelope(fl, unsafe { &f64(z.data) }, 0.5, 2e5, o, l, n, b, bl)
	})!
	w := envelope.envelope(s.fluid.model, z, beta: 0.5, p_start: 2e5)!
	assert json2.decode[json2.Any](half)!.as_map()['points']!.as_array()[0].as_map()['t']!.f64() == w.points[0].t
	// Calls that can't be made.
	for c in [
		ZCase{[0.8, 0.15, -0.05], 1.0, 1e5, 'z[2] = -0.05'},
		ZCase{[1.0, 0.0, 0.0], 1.0, 1e5, 'z has one compound'},
		ZCase{z, 1.5, 1e5, 'beta is 1.5'},
		ZCase{z, math.nan(), 1e5, 'beta is nan'},
		ZCase{z, 1.0, 0.0, 'p_start is 0.0 Pa'},
	] {
		code, got := refusal(fn [fl, c] (o &char, l i32, n &i32, b &char, bl i32) i32 {
			return reflux_envelope(fl, unsafe { &f64(c.z.data) }, c.beta, c.p0, o, l, n, b, bl)
		})
		assert code == bad_argument && got.starts_with(c.why), got
	}
	code, got := refusal(fn [fl] (o &char, l i32, n &i32, b &char, bl i32) i32 {
		return reflux_envelope(fl, unsafe { nil }, 1.0, 1e5, o, l, n, b, bl)
	})
	assert code == bad_argument && got == 'z is NULL'
}

struct ZCase {
	z    []f64
	beta f64
	p0   f64
	why  string
}

// reflux_critical_points is envelope.critical_points on the fluid's F; a
// fluid without F, LKP's, is refused with why.
fn test_critical_points_are_the_v_apis() {
	s := db_m12.pcsaft(['74-82-8', '74-84-0'])!
	fl := add(fluid_item(s))
	defer {
		remove(fl) or {}
	}
	z := [0.6, 0.4]
	text := written(fn [fl, z] (o &char, l i32, n &i32, b &char, bl i32) i32 {
		return reflux_critical_points(fl, unsafe { &f64(z.data) }, o, l, n, b, bl)
	})!
	want := envelope.critical_points(s.fluid.helmholtz()!, z)!
	got := json2.decode[json2.Any](text)!.as_map()['critical_points']!.as_array()
	assert got.len == want.len && got.len >= 1
	for i, c in got {
		cm := c.as_map()
		assert cm.keys() == ['t', 'p', 'v', 'stable']
		assert cm['t']!.f64() == want[i].t && cm['p']!.f64() == want[i].p
	}
	// z is normalised: three times it is the same composition, V per mole.
	// Measured 1.2e-12 apart, the critical point's Newton from z/Σz an ulp
	// apart; an unnormalised z would give V three times (and fail Newton).
	z3 := [1.8, 1.2]
	text3 := written(fn [fl, z3] (o &char, l i32, n &i32, b &char, bl i32) i32 {
		return reflux_critical_points(fl, unsafe { &f64(z3.data) }, o, l, n, b, bl)
	})!
	got3 := json2.decode[json2.Any](text3)!.as_map()['critical_points']!.as_array()
	assert got3.len == got.len
	v1 := got[0].as_map()['v']!.f64()
	v3 := got3[0].as_map()['v']!.f64()
	assert math.abs(v3 / v1 - 1.0) <= 1e-9, '${v1} ${v3}'
	// Methane–ethane's critical T lies between the two compounds' Tc.
	tc := got[0].as_map()['t']!.f64()
	assert tc > 190.0 && tc < 306.0, '${tc}'
	for zs, why in {
		'zero': 'every amount in z must be above 0'
		'neg':  'z[1] = -0.4'
	} {
		zz := if zs == 'zero' { [1.0, 0.0] } else { [0.6, -0.4] }
		code, reason := refusal(fn [fl, zz] (o &char, l i32, n &i32, b &char, bl i32) i32 {
			return reflux_critical_points(fl, unsafe { &f64(zz.data) }, o, l, n, b, bl)
		})
		assert code == bad_argument && reason.starts_with(why), reason
	}
	lk := add(fluid_item(db_m12.lkp(['74-82-8', '74-84-0'])!))
	defer {
		remove(lk) or {}
	}
	code, reason := refusal(fn [lk, z] (o &char, l i32, n &i32, b &char, bl i32) i32 {
		return reflux_critical_points(lk, unsafe { &f64(z.data) }, o, l, n, b, bl)
	})
	assert code == data_error && reason.starts_with('critical points need F(T, V, n)'), reason
}

// reflux_binary_diagram is envelope.txy and pxy on the pair's binary, the
// others absent: acetone–methanol's minimum-boiling azeotrope on SRK with
// MHV2 and NRTL, as `reflux envelope` finds it.
fn test_a_binary_diagram_is_the_v_apis() {
	s := db_m12.ge_cubic(.srk, .mhv2, ['67-64-1', '67-56-1', '7732-18-5'])!
	fl := add(fluid_item(s))
	defer {
		remove(fl) or {}
	}
	text := written(fn [fl] (o &char, l i32, n &i32, b &char, bl i32) i32 {
		return reflux_binary_diagram(fl, 0, 1, txy, 101325.0, o, l, n, b, bl)
	})!
	doc := json2.decode[json2.Any](text)!.as_map()
	assert doc.keys() == ['components', 'kind', 'at', 'branches', 'azeotropes', 'notes']
	assert doc['components']!.as_array().map(it.str()) == ['Acetone', 'Methanol']
	assert doc['kind']!.str() == 'txy' && doc['at']!.f64() == 101325.0
	want := envelope.txy(envelope.binary_of(s.fluid.model, 0, 1)!, 101325.0)!
	az := doc['azeotropes']!.as_array()
	assert az.len == 1
	am := az[0].as_map()
	assert am['x']!.f64() == want.azeotropes[0].x && am['minimum_boiling']!.bool()
	assert am['x']!.f64() > 0.75 && am['x']!.f64() < 0.85
	// P–x–y at a temperature, the compounds either way round.
	pxy_text := written(fn [fl] (o &char, l i32, n &i32, b &char, bl i32) i32 {
		return reflux_binary_diagram(fl, 2, 0, pxy, 330.0, o, l, n, b, bl)
	})!
	pd := json2.decode[json2.Any](pxy_text)!.as_map()
	assert pd['components']!.as_array().map(it.str()) == ['Water', 'Acetone']
	assert pd['kind']!.str() == 'pxy'
	for c in [
		DiagramCase{0, 0, txy, 101325.0, 'a and b are both 0'},
		DiagramCase{-1, 1, txy, 101325.0, 'a is -1: the fluid has 3 compounds, from 0'},
		DiagramCase{0, 3, txy, 101325.0, 'b is 3: the fluid has 3 compounds, from 0'},
		DiagramCase{0, 1, 2, 101325.0, 'no kind 2'},
		DiagramCase{0, 1, txy, math.inf(1), 'at is +inf: a pressure must be finite'},
		DiagramCase{0, 1, pxy, -3.0, 'at is -3.0: a temperature must be finite'},
	] {
		code, reason := refusal(fn [fl, c] (o &char, l i32, n &i32, b &char, bl i32) i32 {
			return reflux_binary_diagram(fl, c.a, c.b, c.kind, c.at, o, l, n, b, bl)
		})
		assert code == bad_argument && reason.starts_with(c.why), reason
	}
}

struct DiagramCase {
	a    i32
	b    i32
	kind i32
	at   f64
	why  string
}

// reflux_psat takes M12's models' compounds alone (thermo.pure_of), and
// where thermo's successive substitution fails, near Tc, the envelope's
// Newton from the model's own critical point answers.
fn test_vapour_pressure_on_m12s_models() {
	for s in [db_m12.cpa(['7732-18-5', '67-56-1'])!, db_m12.pcsaft(['74-82-8', '74-98-6'])!,
		db_m12.ge_cubic(.srk, .mhv2, ['67-64-1', '67-56-1'])!] {
		fl := add(fluid_item(s))
		defer {
			remove(fl) or {}
		}
		m := s.fluid.helmholtz()!
		for j in 0 .. 2 {
			tc := s.fluid.model.components()[j].tc
			t := [0.7 * tc, 0.05 * tc]
			mut out := []f64{len: 2}
			mut status := []i32{len: 2}
			mut buf := []u8{len: 1024}
			code := reflux_psat(fl, i32(j), 2, unsafe { &f64(t.data) }, unsafe { &f64(out.data) },
				unsafe { &i32(status.data) }, &char(buf.data), 1024)
			assert code == ok
			assert status[0] == point_ok, c_text(buf)
			want := thermo.saturation_pressure(thermo.pure_of(m, j)!, t[0])!
			assert out[0] == want, '${s.equation} ${j}'
			// Below CPA's and PC-SAFT's floor in T there's no state.
			if s.equation in ['CPA', 'PC-SAFT'] {
				assert status[1] != point_ok && math.is_nan(out[1])
			}
		}
	}
	// PR's n-butane a millionth below its Tc: thermo's substitution fails
	// there (M10a's step 3), and the envelope's Newton answers.
	s := db_m12.setup(.pr, ['106-97-8', '74-82-8'])!
	fl := add(fluid_item(s))
	defer {
		remove(fl) or {}
	}
	m := s.fluid.helmholtz()! as thermo.Cubic
	pure := thermo.new_cubic(.pr, [m.comps[0]], alphas: [m.alphas[0]])!
	t := [m.comps[0].tc * (1.0 - 1e-6)]
	thermo.saturation_pressure(pure, t[0]) or {
		mut out := []f64{len: 1}
		mut status := []i32{len: 1}
		mut buf := []u8{len: 1024}
		assert reflux_psat(fl, 0, 1, unsafe { &f64(t.data) }, unsafe { &f64(out.data) },
			unsafe { &i32(status.data) }, &char(buf.data), 1024) == ok
		assert status == [point_ok], c_text(buf)
		assert out[0] == envelope.saturation_pressure(pure, t[0])!.p
		return
	}
	assert false, "thermo's substitution converged a millionth below Tc"
}

struct EosCase {
	args EosArgs
	want components.EosSetup
}

struct GeCase {
	args GeArgs
	want components.EosSetup
}

struct EosMistake {
	args EosArgs
	why  string
}

struct GeMistake {
	args GeArgs
	why  string
}
