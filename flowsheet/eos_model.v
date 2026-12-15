module flowsheet

import activity
import components
import eos
import expr
import mixing
import quantity

// M12's models in a file (format 8, D16): `equation = "LKP"`, `"CPA"`,
// `"PC-SAFT"` or `"PSRK"`, and a cubic with an EoS/Gᴱ `mixing` rule over a
// `liquid`'s Gᴱ; each model's parameters and their sources in the report.

// The models format 8 adds, by the name a file gives.
const eos_models = ['LKP', 'CPA', 'PC-SAFT', 'PSRK']

// The EoS/Gᴱ rules a cubic takes (D10). PSRK is its own model.
const mixing_rules = {
	'HV':   mixing.Rule.hv
	'MHV1': .mhv1
	'MHV2': .mhv2
	'WS':   .ws
}

// The keys each of format 8's models takes beyond `equation`.
const eos_keys = {
	'LKP':     ['eos_pairs']
	'CPA':     ['eos_pairs', 'rule']
	'PC-SAFT': ['eos_pairs']
	'PSRK':    []string{}
}

// read_eos_model builds LKP, CPA, PC-SAFT or PSRK from [model], each from
// data/parameters/ with the file's [[model.eos_pairs]] in place of its
// pairs.
fn read_eos_model(mut s Section, db components.Database, names []string, names_line int, format int, equation string) !Modelled {
	if format < 8 {
		return s.fail('equation', '${equation} needs format 8 (M12), and this file is format ${format}',
			[])
	}
	allowed := eos_keys[equation] or { []string{} }
	for key in ['alpha', 'kij', 'kij_overrides', 'liquid', 'vapour', 'poynting', 'henry', 'missing',
		'pairs', 'mixing', 'rule', 'eos_pairs'] {
		if s.has(key) && key !in allowed {
			why := match key {
				'alpha', 'kij', 'kij_overrides', 'mixing' {
					"${key} is a cubic's, and ${equation} has none"
				}
				'eos_pairs' {
					"PSRK's pairs are its groups', from its UNIFAC table"
				}
				'rule' {
					"rule is CPA's combining rule for cross association"
				}
				else {
					"${key} is a γ–φ fluid's, with an activity model as its liquid"
				}
			}
			return s.fail(key, why, [])
		}
	}
	mut rule := ?eos.Rule(none)
	if s.has('rule') {
		text := s.text('rule')!
		rule = match text {
			'CR-1' { eos.Rule.cr1 }
			'ECR' { eos.Rule.ecr }
			else {
				return s.fail('rule', 'rule is "CR-1" or "ECR", not ${text}', quantity.closest(text, [
					'CR-1',
					'ECR',
				]))
			}
		}
	}
	pairs := read_eos_pairs(mut s, db, names, equation)!
	s.finish()!
	setup := build_eos(db, equation, names, pairs, rule) or {
		if err is components.LookupError {
			return file_error(names_line, 'components.names', 'no compound ${err.query}', err.suggestions)
		}
		if pairs.len > 0 && (err.msg().contains('pair') || err.msg().contains('cross')) {
			return s.fail('eos_pairs', err.msg(), [])
		}
		if err.msg().contains('combining rule') {
			return s.fail('equation', '${err.msg()}: by rule', [])
		}
		return file_error(names_line, 'components.names', err.msg(), [])
	}
	return Modelled{
		fluid:     setup.fluid
		report:    eos_report(setup, names, '', [])
		transport: components.mixture(setup.records) or { return s.fail('equation', err.msg(), []) }
	}
}

fn build_eos(db components.Database, equation string, names []string, pairs []components.EosPair, rule ?eos.Rule) !components.EosSetup {
	return match equation {
		'LKP' { db.lkp(names, pairs: pairs)! }
		'CPA' { db.cpa(names, pairs: pairs, rule: rule)! }
		'PC-SAFT' { db.pcsaft(names, pairs: pairs)! }
		else { db.psrk(names)! }
	}
}

// read_eos_pairs reads [[model.eos_pairs]] (D9): two compounds, a and b,
// and a kᵢⱼ `k`, or for association a cross `epsilon` (a temperature, ε/R)
// and `beta`, each an expression in T, checked here at its line.
fn read_eos_pairs(mut s Section, db components.Database, names []string, equation string) ![]components.EosPair {
	if !s.has('eos_pairs') {
		return []
	}
	assoc := equation in ['CPA', 'PC-SAFT']
	mut out := []components.EosPair{}
	for mut t in s.tables('eos_pairs')! {
		a := t.text('a')!
		b := t.text('b')!
		for k, name in [a, b] {
			if name !in names {
				return t.fail(['a', 'b'][k], '${name} is not one of the components', quantity.closest(name,
					names))
			}
		}
		if a == b {
			return t.fail('b', 'a pair is of two components, and this one is ${a} twice', [])
		}
		if !assoc {
			for key in ['epsilon', 'beta'] {
				if t.has(key) {
					return t.fail(key, '${equation} has no association: a pair is its kᵢⱼ, k', [])
				}
			}
		}
		k := if t.has('k') { t.text('k')! } else { '' }
		eps := if t.has('epsilon') { t.text('epsilon')! } else { '' }
		beta := if t.has('beta') { t.text('beta')! } else { '' }
		if k == '' && eps == '' && beta == '' {
			return t.fail('k', if assoc {
				'a pair gives k, or epsilon and beta, or all three'
			} else {
				'a pair gives its kᵢⱼ, k'
			}, [])
		}
		if (eps == '') != (beta == '') {
			return t.fail(if eps == '' { 'epsilon' } else { 'beta' }, 'a cross association needs both epsilon and beta',
				[])
		}
		defs := expr.Definitions{}
		for key, text in {
			'k':       k
			'epsilon': eps
			'beta':    beta
		} {
			if text == '' {
				continue
			}
			d := if key == 'epsilon' {
				quantity.Dimension.temperature.dim()
			} else {
				quantity.Dim{}
			}
			eos.param(text, defs, d, key) or { return t.fail(key, err.msg(), []) }
		}
		t.finish()!
		out << components.EosPair{
			a:    (db.find(a) or { return t.fail('a', err.msg(), []) }).ids.cas
			b:    (db.find(b) or { return t.fail('b', err.msg(), []) }).ids.cas
			k:    k
			eps:  eps
			beta: beta
		}
	}
	return out
}

// read_ge_cubic builds a cubic with an EoS/Gᴱ rule (D10, format 8): its
// `equation`, `mixing`, `liquid` and its [[model.pairs]] and `missing` as a
// γ–φ fluid's, `alpha`, and for Wong–Sandler [[model.eos_pairs]]' kᵢⱼ.
fn read_ge_cubic(mut s Section, db components.Database, names []string, names_line int, format int) !Modelled {
	rule_name := s.text('mixing')!
	if format < 8 {
		return s.fail('mixing', 'an EoS/Gᴱ rule needs format 8 (M12), and this file is format ${format}',
			[])
	}
	rule := mixing_rules[rule_name] or {
		if rule_name == 'PSRK' {
			return s.fail('mixing', 'PSRK is its own model: equation = "PSRK"', [])
		}
		return s.fail('mixing', 'no mixing rule ${rule_name}', quantity.closest(rule_name,
			mixing_rules.keys()))
	}
	if !s.has('equation') {
		return s.fail('mixing', 'a mixing rule is a cubic equation’s: equation = "PR", "SRK", "RK" or "vdW"',
			[])
	}
	equation := s.text('equation')!
	kind := equations[equation] or {
		return s.fail('equation', "${equation} isn't a cubic, and a mixing rule is a cubic's",
			quantity.closest(equation, equations.keys()))
	}
	for key in ['kij', 'kij_overrides'] {
		if s.has(key) {
			return s.fail(key, "the ${rule_name} rule mixes a from the liquid's Gᴱ, in place of kᵢⱼ",
				[])
		}
	}
	for key in ['vapour', 'poynting', 'henry', 'rule'] {
		if s.has(key) {
			return s.fail(key, "${key} is ${if key == 'rule' {
				"CPA's"
			} else {
				"a γ–φ fluid's"
			}}, not a cubic's with a mixing rule",
				[])
		}
	}
	if !s.has('liquid') {
		return s.fail('mixing', 'a mixing rule needs a liquid, the activity model whose Gᴱ it takes',
			[])
	}
	liquid_name := s.text('liquid')!
	liquid := liquid_models[liquid_name] or {
		return s.fail('liquid', 'no activity model ${liquid_name}', quantity.closest(liquid_name,
			liquid_models.keys()))
	}
	missing := if s.has('missing') { s.text('missing')! } else { 'refuse' }
	if missing !in ['refuse', 'ideal'] {
		return s.fail('missing', 'missing is "refuse" or "ideal", not ${missing}', quantity.closest(missing,
			['refuse', 'ideal']))
	}
	alpha := read_alpha(mut s)!
	keys := components.pair_parameters(liquid)
	overrides := read_liquid_pairs(mut s, db, names, keys)!
	if s.has('eos_pairs') && rule != .ws {
		return s.fail('eos_pairs', "kᵢⱼ pairs are Wong–Sandler's, and ${rule_name} has none", [])
	}
	ws := read_eos_pairs(mut s, db, names, 'WS')!
	s.finish()!
	setup := db.ge_cubic(kind, rule, names,
		liquid: liquid
		alpha:  alpha
		pairs:  overrides
		ideal:  missing == 'ideal'
		ws:     ws
	) or {
		if err is components.LookupError {
			return file_error(names_line, 'components.names', 'no compound ${err.query}', err.suggestions)
		}
		if err.msg().starts_with('a pair ') || err.msg().starts_with('the pair ') {
			return s.fail('pairs', err.msg(), [])
		}
		return s.fail('liquid', err.msg(), [])
	}
	return Modelled{
		fluid:     setup.fluid
		report:    eos_report(setup, names, liquid_name, keys)
		transport: components.mixture(setup.records) or { return s.fail('equation', err.msg(), []) }
	}
}

// read_liquid_pairs reads [[model.pairs]], a binary activity model's pairs
// in place of the bank's (M6's D12): a γ–φ fluid's and an EoS/Gᴱ rule's.
fn read_liquid_pairs(mut s Section, db components.Database, names []string, keys []string) ![]components.PairOverride {
	mut overrides := []components.PairOverride{}
	if !s.has('pairs') {
		return overrides
	}
	if keys.len == 0 {
		return s.fail('pairs', "UNIFAC's parameters are its groups', from its table: pairs are NRTL's, UNIQUAC's and Wilson's",
			[])
	}
	for mut t in s.tables('pairs')! {
		a := t.text('a')!
		b := t.text('b')!
		for k, name in [a, b] {
			if name !in names {
				return t.fail(['a', 'b'][k], '${name} is not one of the components', quantity.closest(name,
					names))
			}
		}
		if a == b {
			return t.fail('b', 'a pair is of two components, and this one is ${a} twice', [])
		}
		mut texts := []string{}
		for key in keys {
			text := t.text(key)!
			what := match key {
				'alpha' { 'α' }
				'lambda_ab', 'lambda_ba' { 'Λ' }
				else { 'τ' }
			}
			activity.plain(text, what) or { return t.fail(key, err.msg(), []) }
			texts << text
		}
		t.finish()!
		overrides << components.PairOverride{
			a:     (db.find(a) or { return t.fail('a', err.msg(), []) }).ids.cas
			b:     (db.find(b) or { return t.fail('b', err.msg(), []) }).ids.cas
			texts: texts
		}
	}
	return overrides
}

// eos_report says how one of M12's fluids was built (report format 8): the
// equation, a cubic's rule and its liquid's pairs, each component's
// parameters and their source, each pair's, and the notes.
fn eos_report(setup components.EosSetup, names []string, liquid string, keys []string) ModelReport {
	mut eos_pairs := []PairReport{}
	for p in setup.pairs {
		mut parameters := []ParameterReport{}
		for key, text in {
			'k':       p.k
			'epsilon': p.eps
			'beta':    p.beta
		} {
			if text != '' {
				parameters << ParameterReport{key, text}
			}
		}
		eos_pairs << PairReport{
			a:          names[p.i]
			b:          names[p.j]
			parameters: parameters
			source:     if p.source == 'given' { 'the file' } else { p.source }
		}
	}
	mut comps := []EosComponentReport{}
	for i, name in names {
		comps << EosComponentReport{
			name:       name
			parameters: setup.parameters[i] or { '' }
			source:     setup.sources[i] or { '' }
		}
	}
	mut pairs := []PairReport{}
	mut warnings := []string{}
	if liquid != '' {
		r := liquid_pairs_report(liquid, setup.ge_pairs, names, keys)
		pairs = r.pairs.clone()
		warnings = r.warnings.clone()
	}
	return ModelReport{
		equation: setup.equation
		liquid:   liquid
		pairs:    pairs
		notes:    setup.notes
		warnings: warnings
		eos:      EosReport{
			mixing:     setup.mixing
			rule:       setup.rule
			components: comps
			pairs:      eos_pairs
		}
	}
}
