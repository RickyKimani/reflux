module capi

// Component data and fluids through the C API (M10a step 2): a database
// opened on a data root (D9), its compounds as TOML, and fluids built from
// them with their setup as TOML. The text formats are components' own, so
// that the docs of the data serve every caller.
import activity
import components
import encoding.utf8
import math
import thermo
import transport

// The codes beyond step 1's (reflux.h).
const not_found = i32(-3)
const data_error = i32(-4)
const too_small = i32(-5)

// Equations of state and α functions, as reflux.h numbers them.
const equations = {
	i32(0): thermo.CubicKind.vdw
	1:      .rk
	2:      .srk
	3:      .pr
}
const alphas = {
	i32(0): components.AlphaChoice.equation
	1:      .mathias_copeman
}

// DatabaseItem is what a database's handle refers to.
struct DatabaseItem {
	db components.Database
}

// FluidItem is what a fluid's handle refers to: the fluid, its compounds'
// records, and how it was built, an equation of state's setup or, since
// M10b step 6, a γ–φ fluid's.
struct FluidItem {
	fluid   thermo.Fluid
	records []components.Record
	built   Built
}

type Built = components.EosSetup | components.GammaPhiSetup | components.Setup

fn fluid_item(b Built) FluidItem {
	return match b {
		components.Setup { FluidItem{b.fluid, b.records, b} }
		components.GammaPhiSetup { FluidItem{b.fluid, b.records, b} }
		components.EosSetup { FluidItem{b.fluid, b.records, b} }
	}
}

// transport is the fluid's transport (M5b's D17): water's own, or its
// compounds' correlations by mixing rules, every liquid pair's G 0, a γ–φ
// fluid's as a file's (flowsheet's read_gamma_phi).
fn (f FluidItem) transport() !transport.Model {
	b := f.built
	return match b {
		components.Setup { b.transport()! }
		components.GammaPhiSetup, components.EosSetup { components.mixture(f.records)! }
	}
}

// to_toml is how the fluid was built, as TOML (reflux_fluid_setup).
fn (f FluidItem) to_toml() !string {
	b := f.built
	return match b {
		components.Setup { b.to_toml()! }
		components.GammaPhiSetup { b.to_toml()! }
		components.EosSetup { b.to_toml()! }
	}
}

// CallError is a failure whose code isn't the default for where it happens.
struct CallError {
	Error
	result i32
	reason string
}

fn (e CallError) msg() string {
	return e.reason
}

fn bad(reason string) IError {
	return CallError{
		result: bad_argument
		reason: reason
	}
}

// failed writes an error's reason and returns its code: a CallError's own, a
// lookup's REFLUX_NOT_FOUND, and anything else REFLUX_DATA_ERROR, which is
// what components' other failures are (a file it can't read, or a compound it
// can't build a fluid from).
fn failed(e IError, buf &char, buf_len i32) i32 {
	code := if e is CallError {
		e.result
	} else if e is components.LookupError {
		not_found
	} else {
		data_error
	}
	return fail(code, buf, buf_len, e.msg())
}

// write_text puts text in the caller's buffer, if it fits with its NUL, and
// the room it takes in *needed (reflux.h). If it doesn't fit, the reason says
// so and nothing is written.
fn write_text(text string, out &char, out_len i32, needed &i32, buf &char, buf_len i32) i32 {
	n := text.len + 1
	if needed != unsafe { nil } {
		unsafe {
			*needed = i32(n)
		}
	}
	if out == unsafe { nil } || int(out_len) < n {
		return fail(too_small, buf, buf_len, 'the text takes ${n} bytes, and the buffer has ${out_len}')
	}
	unsafe {
		vmemcpy(out, text.str, text.len)
		out[text.len] = char(0)
	}
	return ok
}

// text_in reads a caller's NUL-terminated UTF-8 text.
fn text_in(p &char, what string) !string {
	if p == unsafe { nil } {
		return bad('${what} is NULL')
	}
	s := unsafe { cstring_to_vstring(p) }
	if !utf8.validate_str(s) {
		return bad("${what} isn't UTF-8")
	}
	return s
}

// texts_in reads a caller's array of n texts.
fn texts_in(p &&char, n i32, what string) ![]string {
	if n < 0 {
		return bad('${what} has ${n} entries')
	}
	if n == 0 {
		return []string{}
	}
	if p == unsafe { nil } {
		return bad('${what} is NULL')
	}
	mut out := []string{cap: int(n)}
	for i in 0 .. int(n) {
		out << text_in(unsafe { p[i] }, '${what}[${i}]')!
	}
	return out
}

// what names an item's kind, for a handle of the wrong one.
fn what(item Item) string {
	return if item is DatabaseItem {
		'a database'
	} else if item is FluidItem {
		'a fluid'
	} else if item is FlowsheetItem {
		'a flowsheet'
	} else {
		'something else'
	}
}

fn database_of(id i64) !components.Database {
	item := get(id) or {
		return CallError{
			result: bad_handle
			reason: err.msg()
		}
	}
	if item is DatabaseItem {
		return item.db
	}
	return CallError{
		result: bad_handle
		reason: 'handle ${id} is ${what(item)}, not a database'
	}
}

fn setup_of(id i64) !FluidItem {
	item := get(id) or {
		return CallError{
			result: bad_handle
			reason: err.msg()
		}
	}
	if item is FluidItem {
		return item
	}
	return CallError{
		result: bad_handle
		reason: 'handle ${id} is ${what(item)}, not a fluid'
	}
}

// reflux_data_root writes the data root a database opens when given none.
@[export: 'reflux_data_root']
pub fn reflux_data_root(out &char, out_len i32, needed &i32) i32 {
	r := enter()
	defer {
		leave(r)
	}
	return write_text(components.data_root(), out, out_len, needed, unsafe { nil }, 0)
}

// reflux_database_open opens a data root, with directories of the caller's
// own compounds after its own.
@[export: 'reflux_database_open']
pub fn reflux_database_open(root &char, extra &&char, n_extra i32, db &i64, buf &char, buf_len i32) i32 {
	r := enter()
	defer {
		leave(r)
	}
	if db == unsafe { nil } {
		return fail(bad_argument, buf, buf_len, 'db is NULL')
	}
	mut dir := ''
	if root != unsafe { nil } {
		dir = text_in(root, 'root') or { return failed(err, buf, buf_len) }
	}
	if dir == '' {
		dir = components.data_root()
	}
	dirs := texts_in(extra, n_extra, 'extra') or { return failed(err, buf, buf_len) }
	d := components.open(dir, dirs) or { return failed(err, buf, buf_len) }
	unsafe {
		*db = add(DatabaseItem{d})
	}
	return ok
}

// reflux_database_index writes every compound's index entry.
@[export: 'reflux_database_index']
pub fn reflux_database_index(db i64, out &char, out_len i32, needed &i32, buf &char, buf_len i32) i32 {
	r := enter()
	defer {
		leave(r)
	}
	d := database_of(db) or { return failed(err, buf, buf_len) }
	text := components.write_index(d.list()) or { return failed(err, buf, buf_len) }
	return write_text(text, out, out_len, needed, buf, buf_len)
}

// reflux_compound writes a compound's component file.
@[export: 'reflux_compound']
pub fn reflux_compound(db i64, query &char, out &char, out_len i32, needed &i32, buf &char, buf_len i32) i32 {
	r := enter()
	defer {
		leave(r)
	}
	d := database_of(db) or { return failed(err, buf, buf_len) }
	q := text_in(query, 'query') or { return failed(err, buf, buf_len) }
	rec := d.find(q) or { return failed(err, buf, buf_len) }
	text := components.write_toml(rec) or { return failed(err, buf, buf_len) }
	return write_text(text, out, out_len, needed, buf, buf_len)
}

// reflux_fluid_new builds a fluid from the database.
@[export: 'reflux_fluid_new']
pub fn reflux_fluid_new(db i64, equation i32, names &&char, nc i32, alpha i32, kij i32, pair_a &&char, pair_b &&char, pair_k &f64, n_overrides i32, fluid &i64, buf &char, buf_len i32) i32 {
	r := enter()
	defer {
		leave(r)
	}
	s := new_setup(db, equation, names, nc, alpha, kij, pair_a, pair_b, pair_k, n_overrides,
		fluid) or { return failed(err, buf, buf_len) }
	unsafe {
		*fluid = add(fluid_item(s))
	}
	return ok
}

// new_setup checks a fluid's arguments and builds it. Everything the caller
// could have got wrong is checked here, so that what setup refuses is the
// data's doing.
fn new_setup(db i64, equation i32, names &&char, nc i32, alpha i32, kij i32, pair_a &&char, pair_b &&char, pair_k &f64, n_overrides i32, fluid &i64) !Built {
	if fluid == unsafe { nil } {
		return bad('fluid is NULL')
	}
	d := database_of(db)!
	if equation in [iapws95, if97] {
		return new_water(d, equation, names, nc, alpha, kij, n_overrides)!
	}
	if equation in eos_names {
		return new_eos(d, equation, names, nc, alpha, kij, pair_a, pair_b, pair_k, n_overrides)!
	}
	kind := equations[equation] or {
		return bad('no equation ${equation}: REFLUX_VDW (0), REFLUX_RK (1), REFLUX_SRK (2), REFLUX_PR (3), REFLUX_IAPWS95 (4), REFLUX_IF97 (5), REFLUX_LKP (6), REFLUX_CPA (7), REFLUX_PCSAFT (8) or REFLUX_PSRK (9)')
	}
	a := alphas[alpha] or {
		return bad('no alpha ${alpha}: REFLUX_ALPHA_EQUATION (0) or REFLUX_ALPHA_MATHIAS_COPEMAN (1)')
	}
	if a == .mathias_copeman && kind != .pr {
		return bad("ChemSep's Mathias–Copeman constants (mc-PR.lib) are fitted for PR, not ${components.equation_name(kind)}")
	}
	if kij !in [i32(0), 1] {
		return bad("kij is ${kij}: 1 for ChemSep's, 0 for none")
	}
	if nc < 1 {
		return bad('a fluid needs at least one compound, and nc is ${nc}')
	}
	// Each compound is found here, so that a compound named twice, two ways,
	// is caught, and an override's names can be matched to the list.
	mut cas := []string{}
	for q in texts_in(names, nc, 'names')! {
		rec := d.find(q)!
		if rec.ids.cas in cas {
			return bad('`${q}` is ${rec.name} (${rec.ids.cas}), which is in the list already')
		}
		cas << rec.ids.cas
	}
	if n_overrides > 0 && pair_k == unsafe { nil } {
		return bad('pair_k is NULL')
	}
	firsts := texts_in(pair_a, n_overrides, 'pair_a')!
	seconds := texts_in(pair_b, n_overrides, 'pair_b')!
	mut overrides := []components.Kij{}
	mut pairs := []string{}
	for i in 0 .. int(n_overrides) {
		k := unsafe { pair_k[i] }
		if !math.is_finite(k) {
			return bad('pair_k[${i}] is ${k}')
		}
		a1 := in_fluid(d, cas, firsts[i], 'pair_a[${i}]')!
		a2 := in_fluid(d, cas, seconds[i], 'pair_b[${i}]')!
		if a1 == a2 {
			return bad('override ${i} pairs `${firsts[i]}` with itself')
		}
		key := if a1 < a2 { '${a1} ${a2}' } else { '${a2} ${a1}' }
		if key in pairs {
			return bad('override ${i} sets the pair `${firsts[i]}`, `${seconds[i]}` again')
		}
		pairs << key
		overrides << components.Kij{
			cas1:    a1
			cas2:    a2
			k:       k
			comment: 'set by the caller'
		}
	}
	return d.setup(kind, cas, alpha: a, kij: kij == 1, overrides: overrides)!
}

// REFLUX_IAPWS95: water alone by IAPWS-95 (M5a's D16); REFLUX_IF97, by IF97
// as a phase model (M5b's D14), since ABI 2.
const iapws95 = i32(4)
const if97 = i32(5)
const water_cas = '7732-18-5'

// new_water checks a water fluid's arguments, which are water's alone, with
// neither α nor kᵢⱼ, and builds it by IAPWS-95 or IF97.
fn new_water(d components.Database, equation i32, names &&char, nc i32, alpha i32, kij i32, n_overrides i32) !components.Setup {
	name := if equation == if97 { 'IF97' } else { 'IAPWS-95' }
	if alpha != 0 {
		return bad('${name} has no α: alpha is REFLUX_ALPHA_EQUATION (0), not ${alpha}')
	}
	if kij != 0 || n_overrides != 0 {
		return bad("${name} is water's alone, with no kij: kij is 0 and n_overrides 0, not ${kij} and ${n_overrides}")
	}
	if nc != 1 {
		return bad("${name} is water's alone: nc is 1, not ${nc}")
	}
	q := texts_in(names, nc, 'names')![0]
	rec := d.find(q)!
	if rec.ids.cas != water_cas {
		return bad("${name} is water's alone: `${q}` is ${rec.name} (${rec.ids.cas})")
	}
	return if equation == if97 { d.if97(q)! } else { d.iapws95(q)! }
}

// Activity models, as reflux.h numbers them, for reflux_fluid_gamma_phi.
const liquids = {
	i32(0): components.LiquidModel.nrtl
	1:      .uniquac
	2:      .wilson
	3:      .unifac
	4:      .unifac_lle
	5:      .unifac_dortmund
}

// REFLUX_IDEAL_GAS: a γ–φ fluid's vapour as the ideal gas.
const ideal_gas = i32(-1)

// reflux_fluid_gamma_phi builds a γ–φ fluid from the database (M6, through
// the C API since M10b step 6): a liquid by an activity model, a vapour by
// the ideal gas or a cubic, as a file's [model] builds one.
@[export: 'reflux_fluid_gamma_phi']
pub fn reflux_fluid_gamma_phi(db i64, liquid i32, names &&char, nc i32, vapour i32, kij i32, poynting i32, henry &&char, n_henry i32, ideal i32, pair_a &&char, pair_b &&char, pair_values &&char, n_pairs i32, fluid &i64, buf &char, buf_len i32) i32 {
	r := enter()
	defer {
		leave(r)
	}
	s := new_gamma_phi(db, liquid, names, nc, vapour, kij, poynting, henry, n_henry, ideal,
		pair_a, pair_b, pair_values, n_pairs, fluid) or { return failed(err, buf, buf_len) }
	unsafe {
		*fluid = add(fluid_item(s))
	}
	return ok
}

// new_gamma_phi checks a γ–φ fluid's arguments as a file's [model] is
// checked (flowsheet's read_gamma_phi), and builds it. What
// components.gamma_phi refuses after is the data's doing: a compound with
// no vapour pressure it can use, a pair the bank lacks.
fn new_gamma_phi(db i64, liquid i32, names &&char, nc i32, vapour i32, kij i32, poynting i32, henry &&char, n_henry i32, ideal i32, pair_a &&char, pair_b &&char, pair_values &&char, n_pairs i32, fluid &i64) !components.GammaPhiSetup {
	if fluid == unsafe { nil } {
		return bad('fluid is NULL')
	}
	d := database_of(db)!
	model := liquids[liquid] or {
		return bad('no liquid ${liquid}: REFLUX_NRTL (0), REFLUX_UNIQUAC (1), REFLUX_WILSON (2), REFLUX_UNIFAC (3), REFLUX_UNIFAC_LLE (4) or REFLUX_UNIFAC_DORTMUND (5)')
	}
	mut cubic := ?thermo.CubicKind(none)
	if vapour != ideal_gas {
		cubic = equations[vapour] or {
			return bad('no vapour ${vapour}: REFLUX_IDEAL_GAS (-1), or a cubic, REFLUX_VDW (0), REFLUX_RK (1), REFLUX_SRK (2) or REFLUX_PR (3)')
		}
	}
	if kij !in [i32(0), 1] {
		return bad("kij is ${kij}: 1 for ChemSep's, 0 for none")
	}
	if kij == 1 && cubic == none {
		return bad("kij is the vapour's equation's, and the vapour is the ideal gas: kij is 0")
	}
	if poynting !in [i32(0), 1] {
		return bad('poynting is ${poynting}: 1 for the Poynting factor, 0 for none')
	}
	if ideal !in [i32(0), 1] {
		return bad('ideal is ${ideal}: 1 for a pair the bank lacks to be ideal, 0 to refuse it')
	}
	if nc < 1 {
		return bad('a fluid needs at least one compound, and nc is ${nc}')
	}
	mut cas := []string{}
	for q in texts_in(names, nc, 'names')! {
		rec := d.find(q)!
		if rec.ids.cas in cas {
			return bad('`${q}` is ${rec.name} (${rec.ids.cas}), which is in the list already')
		}
		cas << rec.ids.cas
	}
	mut solutes := []string{}
	for i, q in texts_in(henry, n_henry, 'henry')! {
		c := in_fluid(d, cas, q, 'henry[${i}]')!
		if c in solutes {
			return bad('henry[${i}] names `${q}` again')
		}
		solutes << c
	}
	keys := components.pair_parameters(model)
	if n_pairs > 0 && keys.len == 0 {
		return bad("${components.liquid_name(model)}'s parameters are its groups', from its table: pairs are NRTL's, UNIQUAC's and Wilson's, and n_pairs is ${n_pairs}")
	}
	firsts := texts_in(pair_a, n_pairs, 'pair_a')!
	seconds := texts_in(pair_b, n_pairs, 'pair_b')!
	values := texts_in(pair_values, n_pairs * i32(keys.len), 'pair_values')!
	mut overrides := []components.PairOverride{}
	mut seen := []string{}
	for i in 0 .. int(n_pairs) {
		a := in_fluid(d, cas, firsts[i], 'pair_a[${i}]')!
		b := in_fluid(d, cas, seconds[i], 'pair_b[${i}]')!
		if a == b {
			return bad('pair ${i} pairs `${firsts[i]}` with itself')
		}
		key := if a < b { '${a} ${b}' } else { '${b} ${a}' }
		if key in seen {
			return bad('pair ${i} gives `${firsts[i]}` and `${seconds[i]}` again')
		}
		seen << key
		texts := values[i * keys.len..(i + 1) * keys.len]
		for k, text in texts {
			symbol := match keys[k] {
				'alpha' { 'α' }
				'lambda_ab', 'lambda_ba' { 'Λ' }
				else { 'τ' }
			}
			activity.plain(text, symbol) or {
				return bad('pair ${i}: ${keys[k]} = ${text}: ${err.msg()}')
			}
		}
		overrides << components.PairOverride{
			a:     a
			b:     b
			texts: texts.clone()
		}
	}
	return d.gamma_phi(cas,
		liquid:   model
		vapour:   cubic
		kij:      kij == 1
		poynting: poynting == 1
		henry:    solutes
		ideal:    ideal == 1
		pairs:    overrides
	)!
}

// in_fluid finds an override's compound, which must be one of the fluid's.
fn in_fluid(d components.Database, cas []string, q string, what string) !string {
	rec := d.find(q)!
	if rec.ids.cas !in cas {
		return bad("${what} is ${rec.name} (${rec.ids.cas}), which isn't in the fluid")
	}
	return rec.ids.cas
}

// reflux_fluid_setup writes how a fluid was built.
@[export: 'reflux_fluid_setup']
pub fn reflux_fluid_setup(fluid i64, out &char, out_len i32, needed &i32, buf &char, buf_len i32) i32 {
	r := enter()
	defer {
		leave(r)
	}
	s := setup_of(fluid) or { return failed(err, buf, buf_len) }
	text := s.to_toml() or { return failed(err, buf, buf_len) }
	return write_text(text, out, out_len, needed, buf, buf_len)
}
