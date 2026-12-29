module capi

// Seeded fuzzing of every exported function (M10a step 6, exit criterion 2):
// handles of every kind, counts right and wrong, codes out of range, strings
// empty, junk or not UTF-8, and values from NaN and ±∞ to denormals. Nothing
// may crash, and every call must keep its contract: a known code, a known
// status for every point, NaN for a point without an answer and finite
// values for one with. Buffers are always the size the call is told: a C
// caller that lies about a buffer's size can't be caught.
import components
import encoding.utf8
import json2
import math
import os
import rand

// c_string reads a NUL-terminated string out of a buffer. (Each _test.v file
// is a program of its own.)
fn c_string(buf []u8) string {
	return unsafe { cstring_to_vstring(&char(buf.data)) }
}

const call_codes = [ok, bad_argument, bad_handle, not_found, data_error, too_small]
const point_statuses = [point_ok, point_bad_input, point_no_convergence, point_no_volume_root,
	point_more_phases, point_phases_swapped, point_outside_envelope, point_supercritical,
	point_not_finite, point_no_value]

// pick is one of xs, chosen by the seeded generator.
fn pick[T](xs []T) T {
	return xs[rand.intn(xs.len) or { 0 }]
}

fn chance(p f64) bool {
	return rand.f64() < p
}

// wild is a value anything might be handed: the edges of a double, or
// something ordinary on a log scale, of either sign.
fn wild() f64 {
	return match rand.intn(12) or { 0 } {
		0 { math.nan() }
		1 { math.inf(1) }
		2 { math.inf(-1) }
		3 { 0.0 }
		4 { -0.0 }
		5 { pick([5e-324, 1e-308, 1e308, -1e308, -1.0, 1.0]) }
		6, 7 { -math.pow(10.0, rand.f64() * 24.0 - 12.0) }
		else { math.pow(10.0, rand.f64() * 24.0 - 12.0) }
	}
}

// plausible is a value near where a flash's inputs live, a T, P, H, V or β,
// so that the flashes get past their checks often enough to run.
fn plausible() f64 {
	return match rand.intn(6) or { 0 } {
		0 { 50.0 + rand.f64() * 600.0 }
		1 { math.pow(10.0, 2.0 + rand.f64() * 6.0) }
		2 { -1e5 + rand.f64() * 1e5 }
		3 { math.pow(10.0, -5.0 + rand.f64() * 3.0) }
		4 { rand.f64() }
		else { wild() }
	}
}

// feed is the amounts of n points of nc compounds: mostly not negative, so
// that points get past the checks, but now and then anything.
fn feed(n int) []f64 {
	z := inputs(n, true)
	return if chance(0.2) { z } else { z.map(math.abs(it)) }
}

// sane says whether a point's T, P (or the like) and feed are what the calls
// accept, by the rules reflux.h gives: finite and above zero, and amounts
// finite, not negative and not all zero. A point that breaks them must be
// REFLUX_POINT_BAD_INPUT.
fn sane(t f64, p f64, z []f64) bool {
	if !math.is_finite(t) || t <= 0.0 || !math.is_finite(p) || p <= 0.0 {
		return false
	}
	mut total := 0.0
	for x in z {
		if !math.is_finite(x) || x < 0.0 {
			return false
		}
		total += x
	}
	return total > 0.0 && math.is_finite(total)
}

// row_of is point i's composition, from z_rows rows.
fn row_of(z []f64, rows int, nc int, i int) []f64 {
	r := if rows == 1 { 0 } else { i }
	return z[r * nc..(r + 1) * nc]
}

fn inputs(n int, nice bool) []f64 {
	return []f64{len: n, init: if nice && chance(0.8) { plausible() } else { wild() }}
}

// count is how many entries an input has: 1, n, or a wrong count now and then.
fn count(n int) int {
	return match rand.intn(10) or { 0 } {
		0 { pick([0, 2, n + 1, -1]) }
		1, 2, 3 { 1 }
		else { n }
	}
}

const fuzz_names = ['methane', 'n-butane', 'nitrogen', 'water', 'CO2', 'carbon dioxide', '74-82-8',
	'', ' ', 'unobtanium', 'methan', 'METHANE', '3967-55-3', 'VNWKTOKETHGBQD-UHFFFAOYSA-N',
	'x'.repeat(5000), 'méthane', '\t', 'n-decane', 'ethane', 'ethanol', '1-butanol']

// c_text is a name to hand over as C text: from the list, or bytes that aren't
// UTF-8. Every one ends in a NUL.
fn c_text() []u8 {
	if chance(0.1) {
		return [u8(0xff), 0xfe, 0x80, 0]
	}
	mut b := pick(fuzz_names).bytes()
	b << 0
	return b
}

// Pool is what the fuzzing calls on: live handles of each kind, and ids that
// aren't, or are no longer, handles.
struct Pool {
	db     i64
	fluids []i64
	nc     []int
	dead   []i64
	// The γ–φ fluids, whose liquid has no Cv and no speed of sound (M6's
	// seam): those two are NaN at a point otherwise answered.
	no_cv []i64
}

// made is a fluid made through the C API: a γ–φ fluid (liquid ≥ 0) or
// water (equation REFLUX_IAPWS95 or REFLUX_IF97, liquid −1).
fn made(db i64, liquid i32, equation i32, names []string, vapour i32, henry []string) !i64 {
	ns := names.map(&char(it.str))
	hs := henry.map(&char(it.str))
	mut id := i64(0)
	mut buf := []u8{len: 256}
	code := if liquid >= 0 {
		reflux_fluid_gamma_phi(db, liquid, unsafe { &&char(ns.data) }, i32(ns.len), vapour,
			0, 1, unsafe { &&char(hs.data) }, i32(hs.len), 0, unsafe { nil }, unsafe { nil },
			unsafe { nil }, 0, &id, &char(buf.data), 256)
	} else {
		reflux_fluid_new(db, equation, unsafe { &&char(ns.data) }, i32(ns.len), 0, 0, unsafe { nil },
			unsafe { nil }, unsafe { nil }, 0, &id, &char(buf.data), 256)
	}
	if code != ok {
		return error(c_string(buf))
	}
	return id
}

fn pool() !Pool {
	db := components.load_default()!
	mut fluids := []i64{}
	mut nc := []int{}
	for s in [
		db.setup(.pr, ['methane', 'n-butane'])!,
		db.setup(.srk, ['methane', 'ethane', 'n-butane'])!,
		db.setup(.pr, ['water'], alpha: .mathias_copeman)!,
		db.setup(.pr, ['water', 'n-decane', 'methane'])!,
	] {
		fluids << add(fluid_item(s))
		nc << s.records.len
	}
	freed := add(fluid_item(db.setup(.pr, ['methane'])!))
	remove(freed)!
	h := add(DatabaseItem{db})
	// ABI 2's fluids (M10b step 6): NRTL with the ideal gas, UNIFAC with
	// PR's vapour and two liquids, UNIQUAC with methane by Henry's law,
	// and water by IAPWS-95 and by IF97.
	no_cv := [made(h, 0, 0, ['ethanol', 'water'], -1, [])!, made(h, 3, 0, ['water', '1-butanol'],
		3, [])!, made(h, 1, 0, ['methane', 'water'], -1, ['methane'])!]
	for id in no_cv {
		fluids << id
		nc << 2
	}
	for equation in [i32(4), 5] {
		fluids << made(h, -1, equation, ['water'], 0, [])!
		nc << 1
	}
	// M12's (step 14): LKP, CPA, PC-SAFT, PSRK, and SRK with MHV2 on NRTL.
	// LKP is a PhaseModel with no F(T, V, n), so no Cv nor speed of sound.
	for equation, names in {
		i32(6): ['methane', 'ethane', 'propane']
		7:      ['water', 'methanol']
		8:      ['methane', 'propane']
		9:      ['acetone', 'water']
	} {
		ns := names.map(&char(it.str))
		mut id := i64(0)
		mut buf := []u8{len: 256}
		assert reflux_fluid_new(h, equation, unsafe { &&char(ns.data) }, i32(ns.len), 0, 1,
			unsafe { nil }, unsafe { nil }, unsafe { nil }, 0, &id, &char(buf.data), 256) == ok, c_string(buf)
		fluids << id
		nc << names.len
	}
	mut no_cv_all := no_cv.clone()
	no_cv_all << fluids[fluids.len - 4]
	amw := ['acetone', 'methanol', 'water'].map(&char(it.str))
	mut ge := i64(0)
	mut buf := []u8{len: 256}
	assert reflux_fluid_ge_cubic(h, 2, 2, 0, unsafe { &&char(amw.data) }, 3, 0, 0, unsafe { nil },
		unsafe { nil }, unsafe { nil }, 0, unsafe { nil }, unsafe { nil }, unsafe { nil }, 0, &ge,
		&char(buf.data), 256) == ok, c_string(buf)
	fluids << ge
	nc << 3
	return Pool{h, fluids, nc, [freed, 0, -1, 1 << 62, -(i64(1) << 63)], no_cv_all}
}

// handle is a live fluid's (with its number of compounds), the database's,
// or one that isn't a handle.
fn (p Pool) handle() (i64, int) {
	r := rand.intn(10) or { 0 }
	if r < 7 {
		k := rand.intn(p.fluids.len) or { 0 }
		return p.fluids[k], p.nc[k]
	}
	if r == 7 {
		return p.db, 3
	}
	return pick(p.dead), 3
}

fn check_code(code i32, what string) {
	assert code in call_codes, '${what}: code ${code}'
}

// points checks a many-point call's statuses and values: a point with an
// answer has finite values, and one without has NaN. It returns the
// statuses, for the tally, or none if the call failed as a whole.
fn points(code i32, status []i32, vals [][]f64, what string) []i32 {
	check_code(code, what)
	if code != ok {
		return []i32{}
	}
	for i, st in status {
		assert st in point_statuses, '${what}: status ${st} at ${i}'
		for v in vals {
			x := v[i]
			if st == point_ok {
				assert math.is_finite(x), '${what}: ${x} at ${i}, an answer'
			} else {
				assert math.is_nan(x), '${what}: ${x} at ${i}, status ${st}'
			}
		}
	}
	return status
}

fn fuzz_props(p Pool) []i32 {
	fl, nc := p.handle()
	n := pick([0, 1, 2, 5, -1])
	nn := if n < 0 { 0 } else { n }
	tl, pl, zr := count(nn), count(nn), count(nn)
	t := inputs(if tl > 0 { tl } else { 1 }, true)
	pp := inputs(if pl > 0 { pl } else { 1 }, true)
	z := feed(nc * (if zr > 0 { zr } else { 1 }))
	mut out := []f64{len: n_props * nn}
	mut lnphi := []f64{len: nn * nc}
	mut phase := []i32{len: nn}
	mut status := []i32{len: nn}
	mut buf := []u8{len: 256}
	root := i32(rand.intn(5) or { 0 }) - 1
	code := reflux_props(fl, root, n, unsafe { &f64(t.data) }, tl, unsafe { &f64(pp.data) },
		pl, unsafe { &f64(z.data) }, zr, unsafe { &f64(out.data) }, unsafe { &f64(lnphi.data) },
		unsafe { &i32(phase.data) }, unsafe { &i32(status.data) }, &char(buf.data), 256)
	// A γ–φ liquid's Cv and w are NaN where it's otherwise answered, and
	// held apart: never infinite, NaN at a point without an answer.
	no_cv := fl in p.no_cv
	mut cols := [][]f64{}
	for k in 0 .. n_props {
		col := unsafe { out[k * nn..(k + 1) * nn] }
		if no_cv && prop_names[k] in ['cv', 'w'] {
			for i, x in col {
				assert math.is_nan(x) || (status[i] == point_ok && math.is_finite(x)), 'props: ${prop_names[k]} ${x}'
			}
			continue
		}
		cols << col
	}
	got := points(code, status, cols, 'props')
	if code == ok {
		for i, ph in phase {
			assert ph == if status[i] == point_ok { ph } else { no_phase }
			assert ph in [no_phase, liquid, vapor]
			// Bad input exactly where the rules are broken.
			ok_in := sane(t[if tl == 1 { 0 } else { i }], pp[if pl == 1 { 0 } else { i }],
				row_of(z, zr, nc, i))
			assert (status[i] == point_bad_input) == !ok_in, 'props: status ${status[i]} for ${t} ${pp} ${z}'
		}
	}
	return got
}

// fuzz_transport calls reflux_transport (M5b's D17), whose every value has
// its own status: a value is finite and above zero, a point without one NaN,
// and a point's three statuses all BAD_INPUT exactly where its rules break.
fn fuzz_transport(p Pool) []i32 {
	fl, nc := p.handle()
	n := pick([0, 1, 2, 5, -1])
	nn := if n < 0 { 0 } else { n }
	tl, pl, zr := count(nn), count(nn), count(nn)
	t := inputs(if tl > 0 { tl } else { 1 }, true)
	pp := inputs(if pl > 0 { pl } else { 1 }, true)
	z := feed(nc * (if zr > 0 { zr } else { 1 }))
	mut out := []f64{len: n_transport * nn}
	mut status := []i32{len: n_transport * nn}
	mut buf := []u8{len: 256}
	label := i32(rand.intn(4) or { 0 }) - 1
	code := reflux_transport(fl, label, n, unsafe { &f64(t.data) }, tl, unsafe { &f64(pp.data) },
		pl, unsafe { &f64(z.data) }, zr, unsafe { &f64(out.data) }, unsafe { &i32(status.data) },
		&char(buf.data), 256)
	check_code(code, 'transport')
	if code != ok {
		return []i32{}
	}
	for i in 0 .. nn {
		ok_in := sane(t[if tl == 1 { 0 } else { i }], pp[if pl == 1 { 0 } else { i }],
			row_of(z, zr, nc, i))
		for k in 0 .. n_transport {
			st := status[k * nn + i]
			x := out[k * nn + i]
			assert st in point_statuses, 'transport: status ${st}'
			if st == point_ok {
				assert math.is_finite(x) && x > 0.0, 'transport: ${x}, a value'
			} else {
				assert math.is_nan(x), 'transport: ${x}, status ${st}'
			}
			assert (st == point_bad_input) == !ok_in, 'transport: status ${st} for ${t} ${pp} ${z}'
		}
	}
	return status
}

fn fuzz_psat(p Pool) []i32 {
	fl, nc := p.handle()
	n := pick([0, 1, 3, -1])
	nn := if n < 0 { 0 } else { n }
	t := inputs(if nn > 0 { nn } else { 1 }, true)
	mut out := []f64{len: nn}
	mut status := []i32{len: nn}
	mut buf := []u8{len: 256}
	j := i32(rand.intn(nc + 3) or { 0 }) - 1
	code := reflux_psat(fl, j, n, unsafe { &f64(t.data) }, unsafe { &f64(out.data) }, unsafe { &i32(status.data) },
		&char(buf.data), 256)
	got := points(code, status, [out], 'psat')
	if code == ok {
		for i, st in status {
			if !sane(t[i], 1.0, [1.0]) {
				assert st == point_bad_input, 'psat: status ${st} at T = ${t[i]}'
			}
		}
	}
	return got
}

fn fuzz_stability(p Pool) []i32 {
	fl, nc := p.handle()
	n := pick([0, 1, 2, -1])
	nn := if n < 0 { 0 } else { n }
	tl, pl, zr := count(nn), count(nn), count(nn)
	t := inputs(if tl > 0 { tl } else { 1 }, true)
	pp := inputs(if pl > 0 { pl } else { 1 }, true)
	z := feed(nc * (if zr > 0 { zr } else { 1 }))
	mut stable := []i32{len: nn}
	mut tm := []f64{len: nn}
	mut w := []f64{len: nn * nc}
	mut status := []i32{len: nn}
	mut buf := []u8{len: 256}
	code := reflux_stability(fl, n, unsafe { &f64(t.data) }, tl, unsafe { &f64(pp.data) }, pl,
		unsafe { &f64(z.data) }, zr, unsafe { &i32(stable.data) }, unsafe { &f64(tm.data) },
		unsafe { &f64(w.data) }, unsafe { &i32(status.data) }, &char(buf.data), 256)
	got := points(code, status, [tm], 'stability')
	if code == ok {
		for i, s in stable {
			assert s == if status[i] == point_ok { s } else { -1 } && s in [i32(-1), 0, 1]
			ok_in := sane(t[if tl == 1 { 0 } else { i }], pp[if pl == 1 { 0 } else { i }],
				row_of(z, zr, nc, i))
			assert (status[i] == point_bad_input) == !ok_in, 'stability: status ${status[i]}'
		}
	}
	return got
}

fn fuzz_flash(p Pool) []i32 {
	fl, nc := p.handle()
	n := pick([0, 1, 2, -1])
	nn := if n < 0 { 0 } else { n }
	al, bl, zr := count(nn), count(nn), count(nn)
	a := inputs(if al > 0 { al } else { 1 }, true)
	b := inputs(if bl > 0 { bl } else { 1 }, true)
	z := feed(nc * (if zr > 0 { zr } else { 1 }))
	mut out := []f64{len: n_flash * nn}
	mut phase := []f64{len: n_phase * nn * n_places}
	mut x := []f64{len: nn * n_places * nc}
	mut n_phases := []i32{len: nn}
	mut status := []i32{len: nn}
	mut buf := []u8{len: 256}
	spec := i32(rand.intn(9) or { 0 }) - 1
	code := reflux_flash(fl, spec, n, unsafe { &f64(a.data) }, al, unsafe { &f64(b.data) },
		bl, unsafe { &f64(z.data) }, zr, unsafe { &f64(out.data) }, unsafe { &f64(phase.data) },
		unsafe { &f64(x.data) }, unsafe { &i32(n_phases.data) }, unsafe { &i32(status.data) },
		&char(buf.data), 256)
	mut cols := [][]f64{}
	for k in 0 .. n_flash {
		cols << out[k * nn..(k + 1) * nn]
	}
	got := points(code, status, cols, 'flash ${spec}')
	if code == ok {
		for i, st in status {
			assert n_phases[i] == if st == point_ok { n_phases[i] } else { 0 }
			assert n_phases[i] in [i32(0), 1, 2, 3]
			// A PT flash's T and P follow props' rules; a feed that breaks
			// them is bad input for every flash.
			ai, bi := a[if al == 1 { 0 } else { i }], b[if bl == 1 { 0 } else { i }]
			zi := row_of(z, zr, nc, i)
			if !sane(1.0, 1.0, zi) || (spec == flash_pt && !sane(ai, bi, zi)) {
				assert st == point_bad_input, 'flash ${spec}: status ${st} for ${ai} ${bi} ${zi}'
			}
		}
	}
	return got
}

fn fuzz_fluid_new(p Pool) {
	db := if chance(0.9) { p.db } else { pick(p.dead) }
	nc := pick([0, 1, 2, 3, -1])
	keep := [][]u8{len: if nc > 0 { nc } else { 1 }, init: c_text()}
	ptrs := keep.map(&char(it.data))
	no := pick([0, 0, 1, 2, -1])
	k := inputs(if no > 0 { no } else { 1 }, false)
	ka := [][]u8{len: if no > 0 { no } else { 1 }, init: c_text()}
	kb := [][]u8{len: if no > 0 { no } else { 1 }, init: c_text()}
	pa := ka.map(&char(it.data))
	pb := kb.map(&char(it.data))
	mut id := i64(0)
	mut buf := []u8{len: 256}
	code := reflux_fluid_new(db, i32(rand.intn(12) or { 0 }) - 1, unsafe { &&char(ptrs.data) },
		nc, i32(rand.intn(4) or { 0 }) - 1, i32(rand.intn(4) or { 0 }) - 1, unsafe { &&char(pa.data) },
		unsafe { &&char(pb.data) }, unsafe { &f64(k.data) }, no, &id, &char(buf.data), 256)
	check_code(code, 'fluid_new')
	if code == ok {
		assert id > 0
		remove(id) or { assert false, 'a new fluid that was no handle' }
	} else {
		assert c_string(buf) != '', 'fluid_new: code ${code} without a reason'
	}
}

// text_call is one of the functions that write text, with its buffer.
fn text_call(which int, h i64, q []u8, out &char, len int, needed &i32, buf &char) i32 {
	return match which {
		0 { reflux_compound(h, &char(q.data), out, len, needed, buf, 256) }
		1 { reflux_database_index(h, out, len, needed, buf, 256) }
		2 { reflux_fluid_setup(h, out, len, needed, buf, 256) }
		else { reflux_data_root(out, len, needed) }
	}
}

fn fuzz_text_out(p Pool) {
	h, _ := p.handle()
	which := rand.intn(4) or { 0 }
	q := c_text()
	mut buf := []u8{len: 256}
	// First the room the text takes, then a buffer at the edge of it: a byte
	// short, exact, a byte over, or anything.
	mut room := i32(0)
	text_call(which, h, q, unsafe { nil }, 0, &room, &char(buf.data))
	len := if room > 0 && chance(0.7) {
		int(room) + pick([-2, -1, 0, 1])
	} else {
		pick([0, 1, 5, 64, 1 << 16])
	}
	if len < 0 {
		return
	}
	mut out := []u8{len: len + 1, init: 0xab}
	mut needed := i32(0)
	code := text_call(which, h, q, &char(out.data), len, &needed, &char(buf.data))
	check_code(code, 'text')
	// Nothing written past the length given.
	assert out[len] == 0xab
	if code == ok {
		assert int(needed) <= len && out[needed - 1] == 0
	}
}

fn fuzz_open() {
	dirs := ['', 'nowhere', components.default_root, components.default_dir, @FILE, 'x'.repeat(3000)]
	mut root := pick(dirs).bytes()
	root << 0
	if chance(0.1) {
		root = [u8(0xff), 0]
	}
	extra := [][]u8{len: 1, init: c_text()}
	pe := extra.map(&char(it.data))
	mut id := i64(0)
	mut buf := []u8{len: 256}
	code := reflux_database_open(&char(root.data), unsafe { &&char(pe.data) }, pick([
		0,
		0,
		1,
		-1,
	]),
		&id, &char(buf.data), 256)
	check_code(code, 'open')
	if code == ok {
		remove(id) or { assert false, 'an open database that was no handle' }
	}
}

fn fuzz_small(p Pool) {
	mut buf := []u8{len: 256}
	match rand.intn(3) or { 0 } {
		0 {
			// Only a dead id may be freed here: the pool's live ones are needed.
			check_code(reflux_free(pick(p.dead), &char(buf.data), 256), 'free')
		}
		1 {
			// Around the version's own length, as well as anywhere.
			k := version().len
			len := pick([0, 1, 3, k - 1, k, k + 1, 64])
			mut v := []u8{len: len + 1, init: 0xab}
			code := reflux_version(&char(v.data), len)
			check_code(code, 'version')
			assert v[len] == 0xab
			// An answer is the whole version, never a cut one.
			if code == ok {
				assert c_string(v) == version()
			}
		}
		else {
			mut live := i64(0)
			assert reflux_collect(&live) == ok && live > 0
		}
	}
}

fn test_every_function_keeps_its_contract_whatever_its_arguments() {
	// CI's seed and count; REFLUX_FUZZ_SEED and REFLUX_FUZZ_CALLS set others,
	// for a longer search by hand.
	seed := os.getenv_opt('REFLUX_FUZZ_SEED') or { '20261105' }.u32()
	n := os.getenv_opt('REFLUX_FUZZ_CALLS') or { '2000' }.int()
	rand.seed([seed, 7])
	p := pool()!
	mut calls := map[string]int{}
	// How many points of each status each function gave, to show the fuzzing
	// gets past the checks into the flashes.
	mut seen := map[string]int{}
	for _ in 0 .. n {
		match rand.intn(13) or { 0 } {
			10 {
				fuzz_gamma_phi(p)
				calls['gamma_phi']++
			}
			11 {
				fuzz_ge_cubic(p)
				calls['ge_cubic']++
			}
			12 {
				// A trace takes up to a second or two: one draw in four.
				if chance(0.25) {
					seen['envelopes ${fuzz_envelopes(p)}']++
					calls['envelopes']++
				}
			}
			0, 1 {
				for st in fuzz_props(p) {
					seen['props ${st}']++
				}
				calls['props']++
			}
			2 {
				for st in fuzz_psat(p) {
					seen['psat ${st}']++
				}
				calls['psat']++
			}
			3 {
				for st in fuzz_stability(p) {
					seen['stability ${st}']++
				}
				calls['stability']++
			}
			4, 5 {
				for st in fuzz_flash(p) {
					seen['flash ${st}']++
				}
				calls['flash']++
			}
			6 {
				fuzz_fluid_new(p)
				calls['fluid_new']++
			}
			8 {
				for st in fuzz_transport(p) {
					seen['transport ${st}']++
				}
				calls['transport']++
			}
			7 {
				fuzz_text_out(p)
				fuzz_open()
				calls['text and open']++
			}
			else {
				fuzz_small(p)
				calls['small']++
			}
		}
	}
	println(calls)
	mut keys := seen.keys()
	keys.sort()
	println(keys.map('${it}: ${seen[it]}').join(', '))
}

// fuzz_gamma_phi calls reflux_fluid_gamma_phi (M10b step 6) with anything:
// models and flags in and out of range, names, solutes and pairs from the
// list or junk, a pair's values as expressions or not.
fn fuzz_gamma_phi(p Pool) {
	db := if chance(0.9) { p.db } else { pick(p.dead) }
	nc := pick([0, 1, 2, 2, 3, -1])
	keep := [][]u8{len: if nc > 0 { nc } else { 1 }, init: c_text()}
	ptrs := keep.map(&char(it.data))
	nh := pick([0, 0, 1, -1])
	henry := [][]u8{len: if nh > 0 { nh } else { 1 }, init: c_text()}
	ph := henry.map(&char(it.data))
	np := pick([0, 0, 1, 2, -1])
	room := if np > 0 { np } else { 1 }
	pa := [][]u8{len: room, init: c_text()}
	pb := [][]u8{len: room, init: c_text()}
	mut values := [][]u8{len: 3 * room, init: pick(['1', '2', '0.3', '1 K', 'x', '', '1/0', '300/T',
		'1e400', '2 J/mol']).bytes()}
	for mut v in values {
		v << 0
	}
	pv := values.map(&char(it.data))
	pap := pa.map(&char(it.data))
	pbp := pb.map(&char(it.data))
	mut id := i64(0)
	mut buf := []u8{len: 256}
	code := reflux_fluid_gamma_phi(db, i32(rand.intn(8) or { 0 }) - 1, unsafe { &&char(ptrs.data) },
		nc, i32(rand.intn(6) or { 0 }) - 2, i32(rand.intn(3) or { 0 }) - 1, i32(rand.intn(3) or { 0 }) - 1,
		unsafe { &&char(ph.data) }, nh, i32(rand.intn(3) or { 0 }) - 1, unsafe { &&char(pap.data) },
		unsafe { &&char(pbp.data) }, unsafe { &&char(pv.data) }, np, &id, &char(buf.data), 256)
	check_code(code, 'gamma_phi')
	if code == ok {
		assert id > 0
		remove(id) or { assert false, 'a new fluid that was no handle' }
	} else {
		assert c_string(buf) != '', 'gamma_phi: code ${code} without a reason'
	}
}

// fuzz_ge_cubic calls reflux_fluid_ge_cubic (M12 step 14) with anything:
// equations, rules, liquids and flags in and out of range, names, pairs and
// Wong–Sandler's kᵢⱼ from the list or junk.
fn fuzz_ge_cubic(p Pool) {
	db := if chance(0.9) { p.db } else { pick(p.dead) }
	nc := pick([0, 1, 2, 2, 3, -1])
	keep := [][]u8{len: if nc > 0 { nc } else { 1 }, init: c_text()}
	ptrs := keep.map(&char(it.data))
	np := pick([0, 0, 1, 2, -1])
	room := if np > 0 { np } else { 1 }
	pa := [][]u8{len: room, init: c_text()}
	pb := [][]u8{len: room, init: c_text()}
	mut values := [][]u8{len: 3 * room, init: pick(['1', '2', '0.3', '1 K', 'x', '', '1/0', '300/T',
		'1e400', '2 J/mol']).bytes()}
	for mut v in values {
		v << 0
	}
	nw := pick([0, 0, 1, -1])
	wroom := if nw > 0 { nw } else { 1 }
	wa := [][]u8{len: wroom, init: c_text()}
	wb := [][]u8{len: wroom, init: c_text()}
	wk := inputs(wroom, false)
	pv := values.map(&char(it.data))
	pap := pa.map(&char(it.data))
	pbp := pb.map(&char(it.data))
	wap := wa.map(&char(it.data))
	wbp := wb.map(&char(it.data))
	mut id := i64(0)
	mut buf := []u8{len: 256}
	code := reflux_fluid_ge_cubic(db, i32(rand.intn(8) or { 0 }) - 1, i32(rand.intn(6) or { 0 }) - 1,
		i32(rand.intn(8) or { 0 }) - 1, unsafe { &&char(ptrs.data) }, nc, i32(rand.intn(3) or { 0 }) - 1,
		i32(rand.intn(3) or { 0 }) - 1, unsafe { &&char(pap.data) }, unsafe { &&char(pbp.data) },
		unsafe { &&char(pv.data) }, np, unsafe { &&char(wap.data) }, unsafe { &&char(wbp.data) },
		unsafe { &f64(wk.data) }, nw, &id, &char(buf.data), 256)
	check_code(code, 'ge_cubic')
	if code == ok {
		assert id > 0
		remove(id) or { assert false, 'a new fluid that was no handle' }
	} else {
		assert c_string(buf) != '', 'ge_cubic: code ${code} without a reason'
	}
}

// envelope_call is one of M12's JSON calls on a fluid: its envelope, its
// critical points or a binary diagram.
fn envelope_call(which int, fl i64, z []f64, a []f64, k []i32, out &char, len int, needed &i32, buf &char) i32 {
	return match which {
		0 { reflux_envelope(fl, unsafe { &f64(z.data) }, a[0], a[1], out, len, needed, buf, 256) }
		1 { reflux_critical_points(fl, unsafe { &f64(z.data) }, out, len, needed, buf, 256) }
		else { reflux_binary_diagram(fl, k[0], k[1], k[2], a[2], out, len, needed, buf, 256) }
	}
}

// fuzz_envelopes calls reflux_envelope, reflux_critical_points and
// reflux_binary_diagram (M12 step 14) with any handle, amounts, vapour
// fraction, start, compounds, kind and T or P: a known code always, and an
// answer that is JSON with every number finite. It returns the code, for
// the tally.
fn fuzz_envelopes(p Pool) i32 {
	fl, nc := p.handle()
	which := rand.intn(3) or { 0 }
	z := if chance(0.8) { feed(nc) } else { inputs(nc, false) }
	a := [pick([1.0, 0.0, 0.5, -0.1, 1.5, math.nan()]), if chance(0.8) {
		pick([1e5, 5e5])
	} else {
		wild()
	}, if chance(0.5) {
		pick([300.0, 101325.0, 350.0])
	} else {
		wild()
	}]
	k := [i32(rand.intn(nc + 2) or { 0 }) - 1, i32(rand.intn(nc + 2) or { 0 }) - 1, i32(rand.intn(4) or {
		0
	}) - 1]
	mut buf := []u8{len: 256}
	mut room := i32(0)
	first := envelope_call(which, fl, z, a, k, unsafe { nil }, 0, &room, &char(buf.data))
	check_code(first, 'envelopes')
	if first != too_small {
		assert c_string(buf) != '', 'envelopes: code ${first} without a reason'
		return first
	}
	mut out := []u8{len: int(room) + 1, init: 0xab}
	mut needed := i32(0)
	code := envelope_call(which, fl, z, a, k, &char(out.data), room, &needed, &char(buf.data))
	assert code == ok, 'envelopes ${which}: code ${code}: ${c_string(buf)}'
	assert out[room] == 0xab && needed == room
	checked(c_string(out), 'envelopes ${which}')
	return code
}

// ---- Flowsheets (M10b step 9) ---------------------------------------------

const fuzz_flowsheets = os.join_path(@VMODROOT, 'testdata', 'flowsheets')
const fuzz_fits = os.join_path(@VMODROOT, 'testdata', 'm8_fit')
const sheet_codes = [ok, bad_argument, bad_handle, not_found, data_error, too_small, flowsheet_error]
const failure_kinds = ['bad_file', 'bad_flowsheet', 'bad_specification', 'flash_failed',
	'no_convergence', 'unbalanced', 'reaction_failed', 'spec_not_met', 'column_failed', 'unit_failed',
	'other']

// The kinds of python unit the fuzzing's callback is: one doing a cooler's
// work honestly, and one writing garbage now and then. A context is its kind
// in its low byte and a seed above it.
const honest = i64(1)
const garbage = i64(2)

// mix is splitmix64's finaliser.
fn mix(x u64) u64 {
	mut z := x + 0x9e3779b97f4a7c15
	z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ^ (z >> 27)) * 0x94d049bb133111eb
	return z ^ (z >> 31)
}

// Draw is the callback's own generator, seeded by what it's given, not by
// the fuzzing's: a study's workers call it from their threads, and the same
// inlets must draw the same garbage for the bits to be the same.
struct Draw {
mut:
	state u64
}

fn (mut d Draw) take(x f64) {
	d.state = mix(d.state ^ math.f64_bits(x))
}

fn (mut d Draw) below(n int) int {
	d.state = mix(d.state)
	return int(d.state % u64(n))
}

fn (mut d Draw) wild() f64 {
	return [math.nan(), math.inf(1), math.inf(-1), 0.0, -0.0, 5e-324, 1e308, -1.0, 1e-12, 1e12,
		1e300, 1e6][d.below(12)]
}

// fuzz_unit is the python units' callback. It checks everything the library
// promises a callback (reflux.h), then does a cooler's work: its inlets'
// flows, summed, at its parameter T and the lowest inlet P, half to each of
// two outlets. As garbage, it then spoils one thing of eleven, or none.
fn fuzz_unit(context i64, unit &char, nc i32, n_in i32, inlets &f64, n_params i32, names &&char, params &f64, n_out i32, outlets &f64, specs &i32, duty &f64, text &char, text_len i32) i32 {
	n := int(nc)
	row := inlet_values(n)
	assert n >= 1 && n_in >= 1 && n_out >= 1 && n_params >= 0 && text_len == unit_text
	name := unsafe { cstring_to_vstring(unit) }
	assert name != '' && utf8.validate_str(name)
	mut d := Draw{u64(context)}
	mut flows := []f64{len: n}
	mut p := math.inf(1)
	for k in 0 .. int(n_in) {
		at := k * row
		for i in 0 .. n {
			f := unsafe { inlets[at + i] }
			assert math.is_finite(f) && f >= 0.0, '${name}: inlet ${k} flow ${f}'
			flows[i] += f
			d.take(f)
		}
		for j in 0 .. n_flash {
			assert math.is_finite(unsafe { inlets[at + n + j] }), '${name}: inlet ${k} value ${j}'
		}
		beta := unsafe { inlets[at + n] }
		assert beta >= 0.0 && beta <= 1.0
		p = math.min(p, unsafe { inlets[at + n + 2] })
		for place in 0 .. n_places {
			base := at + n + n_flash + place * (n_phase + n)
			fraction := unsafe { inlets[base] }
			for j in 0 .. n_phase + n {
				v := unsafe { inlets[base + j] }
				assert if math.is_nan(fraction) { math.is_nan(v) } else { math.is_finite(v) }, '${name}: place ${place} value ${j} ${v}'
			}
		}
	}
	mut t := 300.0
	for k in 0 .. int(n_params) {
		v := unsafe { params[k] }
		key := unsafe { cstring_to_vstring(names[k]) }
		assert math.is_finite(v) && key != '' && utf8.validate_str(key)
		d.take(v)
		if key == 'T' {
			t = v
		}
	}
	assert math.is_nan(unsafe { *duty })
	for j in 0 .. int(n_out) {
		base := j * (n + 2)
		assert unsafe { specs[j] } == -1
		for i in 0 .. n + 2 {
			assert math.is_nan(unsafe { outlets[base + i] })
		}
		for i in 0 .. n {
			share := if n_out == 1 {
				flows[i]
			} else if j == 0 {
				flows[i] * 0.5
			} else if j == 1 {
				flows[i] - flows[i] * 0.5
			} else {
				0.0
			}
			unsafe {
				outlets[base + i] = share
			}
		}
		unsafe {
			outlets[base + n] = t
			outlets[base + n + 1] = p
			specs[j] = flash_pt
		}
	}
	if context & 0xff == honest {
		return 0
	}
	j := d.below(int(n_out))
	base := j * (n + 2)
	unsafe {
		match d.below(16) {
			0 {
				if d.below(2) == 0 {
					write_message(text, text_len, 'Traceback (most recent call last):\nValueError: no')
				}
				return i32(d.below(5)) + 1
			}
			1 {
				outlets[base + d.below(n)] = d.wild()
			}
			2 {
				outlets[base + n] = d.wild()
			}
			3 {
				outlets[base + n + 1] = d.wild()
			}
			4 {
				specs[j] = [i32(-1), 2, 7, 1 << 30][d.below(4)]
			}
			5 {
				specs[j] = flash_ph
				outlets[base + n] = p
				outlets[base + n + 1] = if d.below(2) == 0 { -1e4 } else { d.wild() }
			}
			6 {
				*duty = d.wild()
			}
			7 {
				// Text to its last byte, with no NUL of its own.
				vmemset(text, 97, int(text_len))
			}
			8 {
				text[0] = char(0xff)
				text[1] = char(0)
			}
			9 {
				write_message(text, text_len, 'one\n\ntwo\n')
			}
			10 {
				for i in 0 .. n {
					outlets[base + i] *= 1e300
				}
			}
			else {}
		}
	}
	return 0
}

// fuzz_jacobian is fuzz_unit's own derivatives: honest, those of the cooler it is, a
// share of each inlet's flows, its parameter's T and the lowest inlet's P; and as
// garbage, with one entry spoiled, a row or a column left out, or a failure.
fn fuzz_jacobian(context i64, _ &char, nc i32, n_in i32, inlets &f64, n_params i32, names &&char, _ &f64, n_out i32, outlets &f64, specs &i32, duty f64, jacobian &f64, text &char, text_len i32) i32 {
	n, ni, np, no := int(nc), int(n_in), int(n_params), int(n_out)
	assert n >= 1 && ni >= 1 && no >= 1 && np >= 0 && text_len == unit_text
	assert !math.is_inf(duty, 0)
	rows, cols := no * (n + 2) + 1, ni * (n + 3) + np
	mut d := Draw{u64(context) ^ 0x5f}
	for k in 0 .. rows * cols {
		assert math.is_nan(unsafe { jacobian[k] })
		unsafe {
			jacobian[k] = 0.0
		}
	}
	mut low := 0
	for k in 0 .. ni {
		p := fn [inlets, n] (k int) f64 {
			return unsafe { inlets[k * inlet_values(n) + n + 2] }
		}
		if p(k) < p(low) {
			low = k
		}
		d.take(p(k))
	}
	for j in 0 .. no {
		assert unsafe { specs[j] } in [flash_pt, flash_ph]
		share := if no == 1 {
			1.0
		} else if j < 2 {
			0.5
		} else {
			0.0
		}
		at := j * (n + 2)
		for i in 0 .. n {
			assert math.is_finite(unsafe { outlets[at + i] })
			for k in 0 .. ni {
				unsafe {
					jacobian[(at + i) * cols + k * (n + 3) + i] = share
				}
			}
		}
		unsafe {
			jacobian[(at + n + 1) * cols + low * (n + 3) + n + 1] = 1.0
		}
		for k in 0 .. np {
			if unsafe { cstring_to_vstring(names[k]) } == 'T' {
				unsafe {
					jacobian[(at + n) * cols + ni * (n + 3) + k] = 1.0
				}
			}
		}
	}
	if context & 0xff == honest {
		return 0
	}
	unsafe {
		match d.below(8) {
			0 {
				write_message(text, text_len, if d.below(2) == 0 { 'no slopes today' } else { '' })
				return i32(d.below(5)) + 1
			}
			1, 2 {
				jacobian[d.below(rows * cols)] = d.wild()
			}
			3 {
				c := d.below(cols)
				for r in 0 .. rows {
					jacobian[r * cols + c] = math.nan()
				}
			}
			4 {
				r := d.below(rows)
				for c in 0 .. cols {
					jacobian[r * cols + c] = math.nan()
				}
			}
			5 {
				vmemset(text, 97, int(text_len))
			}
			else {}
		}
	}
	return 0
}

// mutate is a text with up to three mistakes: a line deleted, doubled,
// swapped or given a junk value, junk inserted, or the text cut short.
fn mutate(text string) string {
	junk := ['[', ']', '{', '}', '"', "'", '=', '\n', '[[', '#', 'é', '\xff', ',', '.', ' = 1',
		'[unit.x]\n', 'type = "python"\n', '"1 K"', 'nan', 'inf', '-1', '0', '1e400', '-0', '"x"',
		'1e-400', '"300 furlongs"', 'true', '"-5 bar"', '[]', '{}']
	mut t := text
	for _ in 0 .. rand.intn(4) or { 0 } {
		mut lines := t.split('\n')
		k := rand.intn(lines.len) or { 0 }
		match rand.intn(6) or { 0 } {
			0 {
				lines.delete(k)
			}
			1 {
				lines.insert(k, pick(lines))
			}
			2 {
				eq := lines[k].index('=') or { -1 }
				if eq >= 0 {
					lines[k] = lines[k][..eq + 1] + ' ' + pick(junk)
				}
			}
			3 {
				at := rand.intn(lines[k].len + 1) or { 0 }
				lines[k] = lines[k][..at] + pick(junk) + lines[k][at..]
			}
			4 {
				j := rand.intn(lines.len) or { 0 }
				line := lines[k]
				lines[k] = lines[j]
				lines[j] = line
			}
			else {
				return t[..rand.intn(t.len + 1) or { 0 }]
			}
		}
		t = lines.join('\n')
	}
	return t
}

// Live is a loaded flowsheet the fuzzing holds, with its inputs.
struct Live {
	id     i64
	keys   []string
	values []f64
	units  []string
}

// Sheets is what the flowsheet fuzzing works on.
struct Sheets {
mut:
	db     i64
	fluid  i64
	seeds  []string
	fit    string
	live   []Live
	dead   []i64
	series i64    // a flowsheet with an optimisation, its only use
	tables [2]i64 // one with reconciliations, and one with runs through time
	seen   map[string]int
}

fn sheets(p Pool) !Sheets {
	read := fn (name string) string {
		return os.read_file(os.join_path(fuzz_flowsheets, name)) or { panic(err) }
	}
	reference := read('reference.toml')
	heater := 'type = "heater"\nin = "mixed"\nout = "cold"\noutlet_T = "230 K"'
	python := reference.replace('format = 1', 'format = 7')
	box := 'format = 7\n\n[components]\nnames = ["methane", "ethane", "propane"]\n\n[model]\nequation = "PR"\n\n[feed.a]\nT = "300 K"\nP = "20 bar"\nmolar_flows = { methane = "5 mol/s", ethane = "2 mol/s", propane = "1 mol/s" }\n\n[feed.b]\nT = "250 K"\nP = "25 bar"\nmolar_flows = { methane = "1 mol/s", ethane = "0.5 mol/s", propane = "3 mol/s" }\n\n[unit.box]\ntype = "python"\nclass = "garbage"\nin = ["a", "b"]\nout = ["top", "bottom"]\nparameters = { T = "260 K", n = 3 }\n'
	burner := 'format = 7\n\n[components]\nnames = ["methane", "oxygen", "carbon dioxide", "water", "nitrogen"]\n\n[model]\nequation = "PR"\n\n[feed.air]\nT = "300 K"\nP = "1 bar"\nmolar_flows = { methane = "1 mol/s", oxygen = "3 mol/s", nitrogen = "10 mol/s" }\n\n[unit.burner]\ntype = "python"\nclass = "garbage"\nin = "air"\nout = "flue"\nreacts = true\nparameters = { T = "1500 K" }\n'
	mut s := Sheets{
		db:    p.db
		fluid: p.fluids[0]
		seeds: [reference,
			python.replace(heater, 'type = "python"\nclass = "honest"\nin = "mixed"\nout = "cold"\nparameters = { T = "230 K" }'),
			python.replace(heater, 'type = "python"\nclass = "garbage"\nin = "mixed"\nout = "cold"\nparameters = { T = "230 K" }'),
			read('decanter.toml'), box, box.replace('"garbage"', '"honest"'), burner,
			read('../m13_reconcile/bypass.toml'),
			read('../m13_dynamic/separator.toml').replace('lasts = "30 min"', 'lasts = "8 min"').replace('at = "15 min"', 'at = "6 min"')]
		fit:   os.read_file(os.join_path(fuzz_fits, 'ethane_propane.toml'))!
	}
	code, id, _, _ := sheet_load(s.db, read('series.toml'), 0, 0)
	assert code == ok
	s.series = id
	for k in 0 .. 2 {
		c, table, why, _ := sheet_load(s.db, s.seeds[s.seeds.len - 2 + k], 0, 1 << 16)
		assert c == ok, why
		s.tables[k] = table
	}
	return s
}

// sheet_load loads a text, its classes none (0), both kinds (1), or the
// garbage alone (2), seeded, with room for a failure's report.
fn sheet_load(db i64, text string, which int, room int) (i32, i64, string, string) {
	classes := [[]string{}, ['honest', 'garbage'], ['garbage']][which]
	seed := i64(rand.u32()) << 8
	contexts := [[]i64{}, [seed | honest, seed | garbage], [seed | garbage]][which]
	ptrs := classes.map(&char(it.str))
	f := if which == 0 { UnitFn(unsafe { nil }) } else { fuzz_unit }
	mut id := i64(0)
	mut needed := i32(-1)
	mut out := []u8{len: room + 1, init: 0xab}
	mut buf := []u8{len: 256}
	code := reflux_flowsheet_load(db, &char(text.str), &char(fuzz_flowsheets.str), if chance(0.5) {
		&char(c'f.toml')
	} else {
		unsafe { nil }
	}, f, unsafe { &&char(ptrs.data) }, contexts.data, i32(classes.len), &id, if room == 0
		&& chance(0.5) {
		unsafe { nil }
	} else {
		&char(out.data)
	}, i32(room), &needed, &char(buf.data), 256)
	assert out[room] == 0xab
	assert code in sheet_codes, 'load: code ${code}'
	if code != ok {
		assert c_string(buf) != '', 'load: code ${code} without a reason'
	}
	report := if code == flowsheet_error && needed > 0 && needed <= room {
		c_string(out)
	} else {
		''
	}
	return code, id, c_string(buf), report
}

// checked is a report checked: it parses, every number in it is finite, and
// a failure's kind is one reflux knows.
fn checked(text string, what string) {
	a := json2.decode[json2.Any](text) or {
		assert false, '${what}: not JSON: ${err}\n${text}'
		return
	}
	finite_numbers(a, what)
	m := a.as_map()
	if e := m['error'] {
		if e is map[string]json2.Any {
			got := e['kind'] or { json2.Any('') }
			kind := got.str()
			assert kind in failure_kinds, '${what}: kind ${kind}'
		}
	}
}

fn finite_numbers(a json2.Any, path string) {
	match a {
		[]json2.Any {
			for i, x in a {
				finite_numbers(x, '${path}[${i}]')
			}
		}
		map[string]json2.Any {
			for k, x in a {
				finite_numbers(x, '${path}.${k}')
			}
		}
		f64 {
			assert math.is_finite(a), path
		}
		else {}
	}
}

// sheet_text is one of the calls that write a flowsheet's text: its report,
// its file, its inputs (all or by key), its stream table's layout.
fn sheet_text(which int, id i64, key &char, out &char, len int, needed &i32, buf &char) i32 {
	return match which {
		0 { reflux_flowsheet_report(id, out, len, needed, buf, 256) }
		1 { reflux_flowsheet_text(id, out, len, needed, buf, 256) }
		2 { reflux_flowsheet_inputs(id, key, out, len, needed, buf, 256) }
		else { reflux_flowsheet_layout(id, out, len, needed, buf, 256) }
	}
}

// streamed is a stream table written, at the edge of its room or anywhere,
// with nothing written past the room given, and no number infinite (NaN is
// a phase's absence, or a null).
fn streamed(id i64) i32 {
	mut buf := []u8{len: 256}
	mut room := i64(0)
	reflux_flowsheet_streams(id, unsafe { nil }, 0, &room, &char(buf.data), 256)
	len := if room > 0 && chance(0.7) {
		room + pick([i64(-1), 0, 0, 1])
	} else {
		pick([i64(0), 1, 64, -1])
	}
	mut out := []f64{len: int(math.max(len, 0)) + 1, init: -7.5}
	mut needed := i64(0)
	code := reflux_flowsheet_streams(id, if len == 0 && chance(0.5) {
		unsafe { nil }
	} else {
		unsafe { &f64(out.data) }
	}, len, &needed, &char(buf.data), 256)
	assert code in sheet_codes, 'streams: code ${code}'
	assert out[out.len - 1] == -7.5
	if code != ok {
		assert c_string(buf) != '', 'streams: code ${code} without a reason'
		return code
	}
	assert needed <= len && needed == room
	for x in out[..needed] {
		assert !math.is_inf(x, 0) && x != -7.5, 'streams: ${x}'
	}
	return code
}

// texted is a text call's output, at the edge of its room or anywhere,
// with nothing written past the length given; '' without it.
fn texted(which int, id i64, key &char) (i32, string) {
	mut buf := []u8{len: 256}
	mut room := i32(0)
	sheet_text(which, id, key, unsafe { nil }, 0, &room, &char(buf.data))
	len := if room > 0 && chance(0.7) {
		int(room) + pick([-1, 0, 0, 1])
	} else {
		pick([0, 1, 64, 1 << 20])
	}
	mut out := []u8{len: len + 1, init: 0xab}
	mut needed := i32(0)
	code := sheet_text(which, id, key, &char(out.data), len, &needed, &char(buf.data))
	assert code in sheet_codes, 'text ${which}: code ${code}'
	assert out[len] == 0xab
	if code != ok {
		assert c_string(buf) != '', 'text ${which}: code ${code} without a reason'
		return code, ''
	}
	assert int(needed) <= len && out[needed - 1] == 0
	return code, c_string(out)
}

// handle is a live flowsheet (its index), or anything else: a dead one, a
// fluid, the database, 0.
fn (s Sheets) handle() (i64, int) {
	if s.live.len > 0 && chance(0.8) {
		k := rand.intn(s.live.len) or { 0 }
		return s.live[k].id, k
	}
	dead := if s.dead.len > 0 { pick(s.dead) } else { i64(1) << 40 }
	return pick([s.fluid, s.db, 0, -1, dead]), -1
}

// held is a loaded flowsheet's inputs, from reflux_flowsheet_inputs.
fn held(id i64) Live {
	mut room := i32(0)
	mut buf := []u8{len: 256}
	reflux_flowsheet_inputs(id, unsafe { nil }, unsafe { nil }, 0, &room, &char(buf.data), 256)
	mut out := []u8{len: int(room)}
	assert reflux_flowsheet_inputs(id, unsafe { nil }, &char(out.data), room, &room, &char(buf.data),
		256) == ok
	entries := json2.decode[[]InputEntry](c_string(out)) or { panic(err) }
	return Live{id, entries.map(it.key), entries.map(it.value), entries.map(it.unit)}
}

// tracing is REFLUX_FUZZ_TRACE set: say each call, and a load's text.
fn tracing() bool {
	return os.getenv('REFLUX_FUZZ_TRACE') != ''
}

fn (mut s Sheets) load() {
	text := if chance(0.7) { mutate(pick(s.seeds)) } else { pick(s.seeds) }
	if tracing() {
		eprintln('load:
${text}
-- end')
	}
	db := match rand.intn(40) or { 0 } {
		0 { s.fluid }
		1 {
			if s.dead.len > 0 { pick(s.dead) } else { i64(-1) }
		}
		2 { i64(-1) }
		else { s.db }
	}
	which := pick([0, 1, 1, 1, 2])
	code, id, _, report := sheet_load(db, text, which, pick([0, 64, 1 << 16, 1 << 20]))
	s.seen['load ${code}']++
	if report != '' {
		checked(report, 'load report')
	}
	if code != ok {
		return
	}
	assert id > 0
	// Its own text reads back, with the same classes.
	_, again := texted(1, id, unsafe { nil })
	if again != '' {
		if tracing() {
			eprintln('load again:
${again}
-- end')
		}
		c, other, why, _ := sheet_load(s.db, again, if text.contains('"python"') {
			1
		} else {
			which
		},
			1 << 16)
		if db == s.db {
			assert c == ok, 'a text reflux wrote that it reads back as: ${why}\n${again}'
		}
		if c == ok {
			assert reflux_free(other, unsafe { nil }, 0) == ok
		}
	}
	s.live << held(id)
	if s.live.len > 6 {
		s.drop(rand.intn(s.live.len) or { 0 })
	}
}

fn (mut s Sheets) drop(k int) {
	id := s.live[k].id
	assert reflux_free(id, unsafe { nil }, 0) == ok
	s.live.delete(k)
	s.dead << id
}

fn (mut s Sheets) solve() {
	id, _ := s.handle()
	mut buf := []u8{len: 256}
	warm := pick([i32(0), 1, 1, 1, -1, 2])
	code := reflux_flowsheet_solve(id, warm, &char(buf.data), 256)
	assert code in sheet_codes, 'solve: code ${code}'
	if code != ok {
		assert c_string(buf) != ''
	}
	if code in [ok, flowsheet_error] {
		_, report := texted(0, id, unsafe { nil })
		if report != '' {
			checked(report, 'solve report')
		}
	}
	s.seen['solve ${code}']++
}

fn (mut s Sheets) set() {
	id, k := s.handle()
	mut keys := []string{}
	mut values := []f64{}
	for _ in 0 .. pick([0, 1, 1, 2, 3]) {
		if k >= 0 && s.live[k].keys.len > 0 && chance(0.9) {
			j := rand.intn(s.live[k].keys.len) or { 0 }
			keys << s.live[k].keys[j]
			v := s.live[k].values[j]
			values << if chance(0.8) { v * (1.0 + 0.1 * (rand.f64() - 0.5)) } else { wild() }
		} else {
			keys << pick(['', 'feed.feed.T', 'unit.nothing.T', 'feed.feed', 'unit.cooler.parameters.T',
				'x'.repeat(300)])
			values << plausible()
		}
	}
	ptrs := keys.map(&char(it.str))
	mut buf := []u8{len: 256}
	n := if chance(0.05) { -1 } else { keys.len }
	code := reflux_flowsheet_set(id, unsafe { &&char(ptrs.data) }, values.data, i32(n),
		&char(buf.data), 256)
	assert code in sheet_codes, 'set: code ${code}'
	if code != ok {
		assert c_string(buf) != ''
	}
	s.seen['set ${code}']++
}

fn (mut s Sheets) study() {
	id, k := s.handle()
	mut text := ''
	if k >= 0 && s.live[k].keys.len > 0 && chance(0.8) {
		live := s.live[k]
		j := rand.intn(live.keys.len) or { 0 }
		v, u := live.values[j], live.units[j]
		q := fn [u] (x f64) string {
			return if u == '' { '${x}' } else { '"${x} ${u}"' }
		}
		expr := pick(['cold.T', 'gas.F', 'cooler.duty', 'top.T', 'flue.T', 'box.duty', 'nothing.T',
			'1/0', 'product.n[methane]'])
		text = '[study.s]\nvary = [{ key = "${live.keys[j]}", from = ${q(v * 0.98)}, to = ${q(v * 1.02)}, points = 3 }]\nreport = { x = "${expr}" }\n'
		if chance(0.3) {
			text = mutate(text)
		}
	}
	name := pick(['', 's', 'nope'])
	workers := pick([1, 1, 2, 4, 0, -1, 1 << 30])
	mut out := []u8{len: (1 << 20) + 1, init: 0xab}
	mut needed := i32(0)
	mut buf := []u8{len: 256}
	code := reflux_flowsheet_study(id, if name == '' { unsafe { nil } } else { &char(name.str) },
		if text == '' { unsafe { nil } } else { &char(text.str) }, i32(workers), &char(out.data),
		1 << 20, &needed, &char(buf.data), 256)
	assert code in sheet_codes, 'study: code ${code}'
	assert out[1 << 20] == 0xab
	if code != ok {
		assert c_string(buf) != ''
	}
	if code == ok || (code == flowsheet_error && needed > 0) {
		checked(c_string(out), 'study report')
	}
	s.seen['study ${code}']++
}

fn (mut s Sheets) optimize() {
	real := chance(0.15)
	any, _ := s.handle()
	id := if real { s.series } else { any }
	name := if real { 'best' } else { pick(['', 'best', 'nope']) }
	workers := if real { pick([1, 2]) } else { pick([1, 0, -1, 1 << 30]) }
	mut out := []u8{len: (1 << 20) + 1, init: 0xab}
	mut needed := i32(0)
	mut buf := []u8{len: 256}
	code := reflux_flowsheet_optimize(id, if name == '' { unsafe { nil } } else { &char(name.str) },
		i32(workers), &char(out.data), 1 << 20, &needed, &char(buf.data), 256)
	assert code in sheet_codes, 'optimize: code ${code}'
	assert out[1 << 20] == 0xab
	if code != ok {
		assert c_string(buf) != ''
	} else {
		checked(c_string(out), 'optimize report')
	}
	s.seen['optimize ${code}']++
}

// slopes says whose derivatives are their own: a class the file registered, or not.
fn (mut s Sheets) slopes() {
	id, _ := s.handle()
	names := pick([[]string{}, ['honest'], ['garbage'], ['honest', 'garbage'], ['nobody'], ['']])
	ptrs := names.map(&char(it.str))
	mut buf := []u8{len: 256}
	n := if chance(0.05) { -1 } else { names.len }
	code := reflux_flowsheet_jacobians(id, if chance(0.05) {
		JacobianFn(unsafe { nil })
	} else {
		fuzz_jacobian
	}, unsafe { &&char(ptrs.data) }, i32(n), &char(buf.data), 256)
	assert code in sheet_codes, 'jacobians: code ${code}'
	if code != ok {
		assert c_string(buf) != ''
	}
	s.seen['jacobians ${code}']++
}

// derivatives asks how outputs move with inputs, some of them the file's.
fn (mut s Sheets) derivatives() {
	id, k := s.handle()
	if k >= 0 && chance(0.7) {
		mut why := []u8{len: 256}
		reflux_flowsheet_solve(id, 0, &char(why.data), 256)
	}
	mut outputs, mut keys := []string{}, []string{}
	for _ in 0 .. pick([0, 1, 1, 2]) {
		outputs << pick(['cold.T', 'gas.F', 'cooler.duty', 'top.T', 'flue.T', 'f3.F', 'nothing.T',
			'1/0', '', 'gas.F +', '2'])
	}
	for _ in 0 .. pick([0, 1, 1, 2]) {
		keys << if k >= 0 && s.live[k].keys.len > 0 && chance(0.9) {
			pick(s.live[k].keys)
		} else {
			pick(['', 'feed.feed.T', 'unit.nothing.T', 'unit.cooler.parameters.T'])
		}
	}
	a, b := outputs.map(&char(it.str)), keys.map(&char(it.str))
	mut out := []u8{len: (1 << 20) + 1, init: 0xab}
	mut needed := i32(0)
	mut buf := []u8{len: 256}
	code := reflux_flowsheet_derivatives(id, unsafe { &&char(a.data) }, if chance(0.05) {
		i32(-1)
	} else {
		i32(a.len)
	}, unsafe { &&char(b.data) }, i32(b.len), pick([i32(1), 1, 2, 0, -1]), &char(out.data), 1 << 20,
		&needed, &char(buf.data), 256)
	assert code in sheet_codes, 'derivatives: code ${code}'
	assert out[1 << 20] == 0xab
	if code != ok {
		assert c_string(buf) != ''
	} else {
		checked(c_string(out), 'derivatives')
	}
	s.seen['derivatives ${code}']++
}

// tabled runs a file's reconciliation or its run through time.
fn (mut s Sheets) tabled(dynamic bool) {
	any, _ := s.handle()
	id := if chance(0.7) { s.tables[int(dynamic)] } else { any }
	name := pick(if dynamic {
		['', 'quiet', 'step', 'step', 'nope']
	} else {
		['', 'all', 'wrong', 'one_balance', 'nope']
	})
	what := if dynamic { 'dynamic' } else { 'reconcile' }
	size := pick([1 << 20, 1 << 20, 1 << 20, 64, 0])
	mut out := []u8{len: size + 1, init: 0xab}
	mut needed := i32(0)
	mut buf := []u8{len: 256}
	given := if name == '' { unsafe { nil } } else { &char(name.str) }
	code := if dynamic {
		reflux_flowsheet_dynamic(id, given, &char(out.data), i32(size), &needed, &char(buf.data), 256)
	} else {
		reflux_flowsheet_reconcile(id, given, &char(out.data), i32(size), &needed, &char(buf.data), 256)
	}
	assert code in sheet_codes, '${what}: code ${code}'
	assert out[size] == 0xab
	if code != ok {
		assert c_string(buf) != ''
	}
	if (code == ok || code == flowsheet_error) && needed > 0 && needed <= size {
		checked(c_string(out), '${what} report')
	}
	s.seen['${what} ${code}']++
}

fn (mut s Sheets) fit() {
	text := if chance(0.5) { mutate(s.fit) } else { s.fit }
	name := pick(['', 'kij', 'nope'])
	db := if chance(0.9) { s.db } else { pick([s.fluid, i64(-1)]) }
	mut out := []u8{len: (1 << 20) + 1, init: 0xab}
	mut needed := i32(0)
	mut buf := []u8{len: 256}
	code := reflux_fit(db, &char(text.str), &char(fuzz_fits.str), &char(c'f.toml'), if name == '' {
		unsafe { nil }
	} else {
		&char(name.str)
	}, &char(out.data), 1 << 20, &needed, &char(buf.data), 256)
	assert code in sheet_codes, 'fit: code ${code}'
	assert out[1 << 20] == 0xab
	if code != ok {
		assert c_string(buf) != ''
	}
	if code == ok || (code == flowsheet_error && needed > 0) {
		checked(c_string(out), 'fit report')
	}
	s.seen['fit ${code}']++
}

fn test_every_flowsheet_function_keeps_its_contract_whatever_its_arguments() {
	// M10b's criterion 9: texts with mistakes in them, handles of every
	// kind, keys and values right and wrong, studies, optimisations and fits,
	// and a python unit's callback writing garbage. Nothing may crash; every
	// call returns a known code with its reason, writes no further than it's
	// told, and every report it writes is JSON with every number finite.
	seed := os.getenv_opt('REFLUX_FUZZ_SEED') or { '20261207' }.u32()
	n := os.getenv_opt('REFLUX_FUZZ_SHEETS') or { '400' }.int()
	rand.seed([seed, 11])
	p := pool()!
	mut s := sheets(p)!

	// REFLUX_FUZZ_TRACE=1 says each call before it's made, to find a hang.
	trace := tracing()
	for i in 0 .. n {
		op := rand.intn(26) or { 0 }
		if trace {
			eprintln('${i}: ${op}')
		}
		match op {
			0, 1, 2, 3, 4 {
				s.load()
			}
			5, 6, 7, 8 {
				s.solve()
			}
			9, 10 {
				which := rand.intn(5) or { 0 }
				id, _ := s.handle()
				if which == 4 {
					s.seen['streams ${streamed(id)}']++
					continue
				}
				key := pick(['', 'feed.feed.T', 'unit.nothing.T', 'unit.cooler.parameters.T'])
				code, _ := texted(which, id, if key == '' { unsafe { nil } } else { &char(key.str) })
				s.seen['text ${which} ${code}']++
			}
			11, 12 {
				s.set()
			}
			13, 14 {
				s.study()
			}
			15 {
				s.optimize()
			}
			16 {
				if s.live.len > 0 && chance(0.5) {
					s.drop(rand.intn(s.live.len) or { 0 })
				} else {
					mut buf := []u8{len: 256}
					// Only what isn't a live handle of the fuzzing's own.
					id, k := s.handle()
					if k < 0 && id !in [s.fluid, s.db] {
						check_code(reflux_free(id, &char(buf.data), 256), 'free')
					}
				}
			}
			17 {
				s.fit()
			}
			18, 19 {
				s.slopes()
			}
			20, 21 {
				s.derivatives()
			}
			22 {
				s.tabled(false)
			}
			23 {
				s.tabled(true)
			}
			else {
				fuzz_gamma_phi(p)
				s.seen['gamma_phi']++
			}
		}
	}
	mut keys := s.seen.keys()
	keys.sort()
	println(keys.map('${it}: ${s.seen[it]}').join(', '))
}
