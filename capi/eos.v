module capi

// M12's fluids through the C API (step 14, D16): LKP, CPA, PC-SAFT and
// PSRK by reflux_fluid_new's new equation codes, and a cubic with an EoS/Gᴱ
// rule by reflux_fluid_ge_cubic, each as a file's [model] builds it
// (flowsheet's read_eos_model and read_ge_cubic).
import activity
import components
import math
import mixing

// M12's equations of state, as reflux.h numbers them.
const lkp = i32(6)
const cpa = i32(7)
const pcsaft = i32(8)
const psrk = i32(9)
const eos_names = {
	lkp:    'LKP'
	cpa:    'CPA'
	pcsaft: 'PC-SAFT'
	psrk:   'PSRK'
}

// EoS/Gᴱ rules, as reflux.h numbers them, for reflux_fluid_ge_cubic.
const rules = {
	i32(0): mixing.Rule.hv
	1:      .mhv1
	2:      .mhv2
	3:      .ws
}

// new_eos checks an M12 equation's arguments to reflux_fluid_new and builds
// it: alpha REFLUX_ALPHA_EQUATION; kij 1, the parameter files' pairs (PSRK's
// its table's); overrides a pair's kᵢⱼ, as a file's [[model.eos_pairs]]'s k.
fn new_eos(d components.Database, equation i32, names &&char, nc i32, alpha i32, kij i32, pair_a &&char, pair_b &&char, pair_k &f64, n_overrides i32) !components.EosSetup {
	name := eos_names[equation] or { return bad('no equation ${equation}') }
	if alpha != 0 {
		return bad('${name} has no α to choose: alpha is REFLUX_ALPHA_EQUATION (0), not ${alpha}')
	}
	if kij != 1 {
		return bad("kij is ${kij}: ${name}'s pairs are its parameter file's, so kij is 1")
	}
	if equation == psrk && n_overrides != 0 {
		return bad("PSRK's pairs are its groups', from its UNIFAC table: n_overrides is 0, not ${n_overrides}")
	}
	if nc < 1 {
		return bad('a fluid needs at least one compound, and nc is ${nc}')
	}
	cas := compounds_in(d, names, nc)!
	if n_overrides > 0 && pair_k == unsafe { nil } {
		return bad('pair_k is NULL')
	}
	firsts := texts_in(pair_a, n_overrides, 'pair_a')!
	seconds := texts_in(pair_b, n_overrides, 'pair_b')!
	mut pairs := []components.EosPair{}
	mut seen := []string{}
	for i in 0 .. int(n_overrides) {
		k := unsafe { pair_k[i] }
		if !math.is_finite(k) {
			return bad('pair_k[${i}] is ${k}')
		}
		a := in_fluid(d, cas, firsts[i], 'pair_a[${i}]')!
		b := in_fluid(d, cas, seconds[i], 'pair_b[${i}]')!
		if a == b {
			return bad('override ${i} pairs `${firsts[i]}` with itself')
		}
		key := if a < b { '${a} ${b}' } else { '${b} ${a}' }
		if key in seen {
			return bad('override ${i} sets the pair `${firsts[i]}`, `${seconds[i]}` again')
		}
		seen << key
		// The shortest text that reads back to k exactly.
		pairs << components.EosPair{
			a: a
			b: b
			k: k.str()
		}
	}
	return match equation {
		lkp { d.lkp(cas, pairs: pairs)! }
		cpa { d.cpa(cas, pairs: pairs)! }
		pcsaft { d.pcsaft(cas, pairs: pairs)! }
		else { d.psrk(cas)! }
	}
}

// compounds_in finds the nc compounds named, each once, by CAS number.
fn compounds_in(d components.Database, names &&char, nc i32) ![]string {
	mut cas := []string{}
	for q in texts_in(names, nc, 'names')! {
		rec := d.find(q)!
		if rec.ids.cas in cas {
			return bad('`${q}` is ${rec.name} (${rec.ids.cas}), which is in the list already')
		}
		cas << rec.ids.cas
	}
	return cas
}

// reflux_fluid_ge_cubic builds a cubic with an EoS/Gᴱ mixing rule (M12's
// D10), as a file's [model] with `mixing` builds one.
@[export: 'reflux_fluid_ge_cubic']
pub fn reflux_fluid_ge_cubic(db i64, equation i32, rule i32, liquid i32, names &&char, nc i32, alpha i32, ideal i32, pair_a &&char, pair_b &&char, pair_values &&char, n_pairs i32, ws_a &&char, ws_b &&char, ws_k &f64, n_ws i32, fluid &i64, buf &char, buf_len i32) i32 {
	r := enter()
	defer {
		leave(r)
	}
	s := new_ge_cubic(db, equation, rule, liquid, names, nc, alpha, ideal, pair_a, pair_b,
		pair_values, n_pairs, ws_a, ws_b, ws_k, n_ws, fluid) or { return failed(err, buf, buf_len) }
	unsafe {
		*fluid = add(fluid_item(s))
	}
	return ok
}

// new_ge_cubic checks a cubic with a rule's arguments as a file's [model]
// is checked (flowsheet's read_ge_cubic), and builds it.
fn new_ge_cubic(db i64, equation i32, rule i32, liquid i32, names &&char, nc i32, alpha i32, ideal i32, pair_a &&char, pair_b &&char, pair_values &&char, n_pairs i32, ws_a &&char, ws_b &&char, ws_k &f64, n_ws i32, fluid &i64) !components.EosSetup {
	if fluid == unsafe { nil } {
		return bad('fluid is NULL')
	}
	d := database_of(db)!
	kind := equations[equation] or {
		return bad("no equation ${equation}: a mixing rule is a cubic's, REFLUX_VDW (0), REFLUX_RK (1), REFLUX_SRK (2) or REFLUX_PR (3)")
	}
	ru := rules[rule] or {
		return bad('no rule ${rule}: REFLUX_HV (0), REFLUX_MHV1 (1), REFLUX_MHV2 (2) or REFLUX_WS (3); PSRK is its own equation, REFLUX_PSRK')
	}
	model := liquids[liquid] or {
		return bad('no liquid ${liquid}: REFLUX_NRTL (0), REFLUX_UNIQUAC (1), REFLUX_WILSON (2), REFLUX_UNIFAC (3), REFLUX_UNIFAC_LLE (4) or REFLUX_UNIFAC_DORTMUND (5)')
	}
	a := alphas[alpha] or {
		return bad('no alpha ${alpha}: REFLUX_ALPHA_EQUATION (0) or REFLUX_ALPHA_MATHIAS_COPEMAN (1)')
	}
	if a == .mathias_copeman && kind != .pr {
		return bad("ChemSep's Mathias–Copeman constants (mc-PR.lib) are fitted for PR, not ${components.equation_name(kind)}")
	}
	if ideal !in [i32(0), 1] {
		return bad('ideal is ${ideal}: 1 for a pair the bank lacks to be ideal, 0 to refuse it')
	}
	if n_ws != 0 && ru != .ws {
		return bad("kᵢⱼ pairs are Wong–Sandler's: n_ws is 0, not ${n_ws}")
	}
	if nc < 1 {
		return bad('a fluid needs at least one compound, and nc is ${nc}')
	}
	cas := compounds_in(d, names, nc)!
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
		pa := in_fluid(d, cas, firsts[i], 'pair_a[${i}]')!
		pb := in_fluid(d, cas, seconds[i], 'pair_b[${i}]')!
		if pa == pb {
			return bad('pair ${i} pairs `${firsts[i]}` with itself')
		}
		key := if pa < pb { '${pa} ${pb}' } else { '${pb} ${pa}' }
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
			a:     pa
			b:     pb
			texts: texts.clone()
		}
	}
	if n_ws > 0 && ws_k == unsafe { nil } {
		return bad('ws_k is NULL')
	}
	ws_firsts := texts_in(ws_a, n_ws, 'ws_a')!
	ws_seconds := texts_in(ws_b, n_ws, 'ws_b')!
	mut ws := []components.EosPair{}
	mut ws_seen := []string{}
	for i in 0 .. int(n_ws) {
		k := unsafe { ws_k[i] }
		if !math.is_finite(k) {
			return bad('ws_k[${i}] is ${k}')
		}
		pa := in_fluid(d, cas, ws_firsts[i], 'ws_a[${i}]')!
		pb := in_fluid(d, cas, ws_seconds[i], 'ws_b[${i}]')!
		if pa == pb {
			return bad('ws pair ${i} pairs `${ws_firsts[i]}` with itself')
		}
		key := if pa < pb { '${pa} ${pb}' } else { '${pb} ${pa}' }
		if key in ws_seen {
			return bad('ws pair ${i} gives `${ws_firsts[i]}` and `${ws_seconds[i]}` again')
		}
		ws_seen << key
		ws << components.EosPair{
			a: pa
			b: pb
			k: k.str()
		}
	}
	return d.ge_cubic(kind, ru, cas,
		liquid: model
		alpha:  a
		pairs:  overrides
		ideal:  ideal == 1
		ws:     ws
	)!
}
