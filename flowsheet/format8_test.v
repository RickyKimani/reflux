// Format 8 (M12 step 13, D16): LKP, CPA, PC-SAFT and PSRK in a file, a
// cubic with an EoS/Gᴱ rule over its liquid's Gᴱ, [[model.eos_pairs]], and
// report format 8's model.eos; each refusal at its line. The four golden
// files are the base, each built against Database's own fluid.
import components
import eos
import flowsheet { FlowsheetError, Loaded }
import math
import thermo
import os

const db = components.load_default() or { panic(err) }

// bits is each number's own bits: == on arrays of floats takes 0.0 for -0.0.
fn bits(a []f64) []u64 {
	return a.map(math.f64_bits(it))
}

fn text_of(name string) string {
	return os.read_file(os.join_path(@VMODROOT, 'testdata', 'flowsheets', '${name}.toml')) or {
		panic(err)
	}
}

fn load(text string) !Loaded {
	return flowsheet.load_text(text, db: db)!
}

// with is a golden file with a text replaced, which must be there once.
fn with(name string, a string, b string) string {
	t := text_of(name)
	assert t.count(a) == 1, '${name}: ${a}'
	return t.replace(a, b)
}

// lined is the 1-based line of a text's first occurrence in a golden file.
fn lined(name string, text string) int {
	t := text_of(name)
	assert t.contains(text), '${name}: ${text}'
	return t.all_before(text).count('\n') + 1
}

fn refused(text string, line int, key string, want string, suggestion string) {
	load(text) or {
		assert err is FlowsheetError, err.msg()
		e := err as FlowsheetError
		assert e.line == line, 'line ${e.line}, not ${line}: ${err.msg()}'
		assert e.key == key, 'key ${e.key}, not ${key}: ${err.msg()}'
		assert e.reason.contains(want), err.msg()
		if suggestion != '' {
			assert suggestion in e.suggestions, err.msg()
		}
		return
	}
	assert false, 'accepted: ${want}'
}

// Each golden file's fluid is the one Database builds for its names: the
// same F at a state, or ln φ for LKP, so the file changes no number; its
// report says how it was built.
fn test_each_model_is_the_databases() {
	names := {
		'lkp_gas':       ['methane', 'ethane', 'propane', 'n-butane', 'n-pentane']
		'cpa_decanter':  ['water', 'methanol', 'n-hexane']
		'mhv2_nrtl':     ['acetone', 'methanol', 'water']
		'psrk_absorber': ['methane', 'carbon dioxide', 'methanol']
	}
	for file, ns in names {
		l := load(text_of(file))!
		want := match file {
			'lkp_gas' { db.lkp(ns)! }
			'cpa_decanter' { db.cpa(ns)! }
			'mhv2_nrtl' { db.ge_cubic(.srk, .mhv2, ns, liquid: .nrtl)! }
			else { db.psrk(ns)! }
		}
		n := []f64{len: ns.len, init: 1.0 / f64(ns.len)}
		for t in [250.0, 300.0, 350.0] {
			for root in [thermo.Root.liquid, .vapor] {
				a := l.fluid.model.phase(t, 1e6, n, root) or { continue }
				b := want.fluid.model.phase(t, 1e6, n, root)!
				assert a.v == b.v && bits(a.ln_phi) == bits(b.ln_phi), '${file} at ${t} K'
			}
		}
		e := l.model.eos or { panic('${file}: no model.eos') }
		assert l.model.equation == want.equation
		assert e.components.map(it.name) == ns
		assert e.components.map(it.parameters) == want.parameters
		assert e.components.map(it.source) == want.sources
		assert e.pairs.len == want.pairs.len
		assert e.mixing == want.mixing && e.rule == want.rule
		l.solve()!
	}
}

// A model's report: CPA's rule and pairs with their sources; a cubic with a
// rule its liquid's pairs, as a γ–φ fluid's.
fn test_the_reports_model() {
	cpa := load(text_of('cpa_decanter'))!.model
	e := cpa.eos or { panic('no eos') }
	assert e.rule == 'ECR' && e.mixing == ''
	assert e.pairs.map('${it.a} ${it.b}') == ['water methanol', 'methanol n-hexane']
	assert e.pairs[0].parameters.map('${it.name} ${it.text}') == ['k -0.09']
	assert e.pairs[0].source.starts_with('Kontogeorgis et al. 2006, Part 2')
	assert e.components[2].parameters.starts_with('inert: ')
	assert cpa.notes == ["Elliott's combining rule, as Water–Methanol's kᵢⱼ was fitted"]
	mhv2 := load(text_of('mhv2_nrtl'))!
	m := mhv2.model
	assert m.equation == 'SRK with MHV2' && m.liquid == 'NRTL'
	assert m.pairs.map('${it.a} ${it.b}') == ['acetone methanol', 'acetone water', 'methanol water']
	assert m.pairs.all(it.source.starts_with('nrtl.ipd line '))
	assert (m.eos or { panic('no eos') }).mixing == 'MHV2'
	rep := mhv2.report(mhv2.solve()!)
	assert rep.format == flowsheet.report_format
	assert rep.table().contains("SRK with MHV2: a mixed from NRTL's Gᴱ.")
	assert !rep.table().contains('the vapour')
	// Every other model's report leaves model.eos out, as format 7 had it.
	dec := flowsheet.load(os.join_path(@VMODROOT, 'testdata', 'flowsheets', 'decanter.toml'))!
	j := dec.report(dec.solve()!).json()
	assert !j.contains('"eos"')
}

// [[model.eos_pairs]] replace the file's pairs, each with "the file" as its
// source; PC-SAFT and CPA take a cross association too.
fn test_eos_pairs_replace_the_files() {
	pair := '[model]\nequation = "CPA"\n\n[[model.eos_pairs]]\na = "water"\nb = "methanol"\nk = "-0.05"\n'
	l := load(with('cpa_decanter', '[model]\nequation = "CPA"\n', pair))!
	e := l.model.eos or { panic('no eos') }
	assert e.pairs[0].parameters.map('${it.name} ${it.text}') == ['k -0.05']
	assert e.pairs[0].source == 'the file'
	want := db.cpa(['water', 'methanol', 'n-hexane'],
		pairs: [components.EosPair{
			a: 'water'
			b: 'methanol'
			k: '-0.05'
		}]
	)!
	n := [0.45, 0.15, 0.40]
	a := l.fluid.model.phase(300.0, 1e5, n, .liquid)!
	b := want.fluid.model.phase(300.0, 1e5, n, .liquid)!
	assert bits(a.ln_phi) == bits(b.ln_phi)
	pc := '[model]\nequation = "PC-SAFT"\n\n[[model.eos_pairs]]\na = "water"\nb = "methanol"\nk = "0.01"\nepsilon = "2400 K"\nbeta = "0.03"\n'
	p := load(with('cpa_decanter', '[model]\nequation = "CPA"\n', pc))!
	pe := p.model.eos or { panic('no eos') }
	assert pe.pairs[0].parameters.map(it.name) == ['k', 'epsilon', 'beta']
	p.solve()!
	ws := '[model]\nequation = "PR"\nmixing = "WS"\nliquid = "NRTL"\n\n[[model.eos_pairs]]\na = "acetone"\nb = "water"\nk = "0.25"\n'
	w := load(with('mhv2_nrtl', '[model]\nequation = "SRK"\nmixing = "MHV2"\nliquid = "NRTL"\n',
		ws))!
	we := w.model.eos or { panic('no eos') }
	assert we.mixing == 'WS' && we.pairs.len == 1 && we.pairs[0].a == 'acetone'
	w.solve()!
}

// Each new model's format 8 file writes back, and reads to the same model.
fn test_a_format_8_file_writes_back() {
	for name in ['lkp_gas', 'cpa_decanter', 'mhv2_nrtl', 'psrk_absorber'] {
		l := load(text_of(name))!
		again := load(l.write())!
		assert again.model == l.model, name
	}
	pair := '[model]\nequation = "CPA"\n\n[[model.eos_pairs]]\na = "water"\nb = "methanol"\nk = "-0.05"\n'
	l := load(with('cpa_decanter', '[model]\nequation = "CPA"\n', pair))!
	// Nested tables are written inline (write_table).
	assert l.write().contains('eos_pairs = [{')
	assert load(l.write())!.model == l.model
}

fn test_a_wrong_model_is_refused_at_its_line() {
	lkp := lined('lkp_gas', 'equation =')
	eq := 'equation = "LKP"'
	refused(with('lkp_gas', 'format = 8', 'format = 7'), lkp, 'model.equation', 'LKP needs format 8',
		'')
	refused(with('lkp_gas', 'format = 8', 'format = 7').replace(eq, 'equation = "LPK"'),
		lkp, 'model.equation', 'no equation LPK', '')
	for key, why in {
		'kij = true':       "kij is a cubic's, and LKP has none"
		'alpha = "Soave"':  "alpha is a cubic's"
		'liquid = "NRTL"':  "liquid is a γ–φ fluid's"
		'poynting = false': "poynting is a γ–φ fluid's"
		'rule = "ECR"':     "rule is CPA's combining rule"
	} {
		refused(with('lkp_gas', eq, '${eq}\n${key}'), lkp + 1, 'model.${key.all_before(' ')}',
			why, '')
	}
	refused(with('lkp_gas', eq, '${eq}\nmixing = "HV"'), lkp, 'model.equation', "LKP isn't a cubic",
		'')
	psrk := with('psrk_absorber', 'equation = "PSRK"', 'equation = "PSRK"\n\n[[model.eos_pairs]]\na = "methane"\nb = "methanol"\nk = "0.1"')
	refused(psrk, lined('psrk_absorber', 'equation =') + 3, 'model.eos_pairs', "PSRK's pairs are its groups'",
		'')
	cpa := lined('cpa_decanter', 'equation =')
	refused(with('cpa_decanter', 'equation = "CPA"', 'equation = "CPA"\nrule = "CR-2"'), cpa + 1,
		'model.rule', 'rule is "CR-1" or "ECR", not CR-2', 'CR-1')
	// A compound with no parameters, refused at the components' names.
	names := lined('cpa_decanter', 'names =')
	refused(with('cpa_decanter', 'n-hexane = 0.40', 'acetone = 0.40').replace('"n-hexane"]',
		'"acetone"]'), names, 'components.names', 'no CPA parameters for Acetone', '')
	refused(with('cpa_decanter', 'n-hexane = 0.40', 'benzaldehyde = 0.40').replace('"n-hexane"]',
		'"benzaldehyde"]').replace('"CPA"', '"PC-SAFT"'), names, 'components.names', 'PC-SAFT refuses Benzaldehyde',
		'')
}

fn test_a_wrong_eos_pair_is_refused_at_its_line() {
	head := '[model]\nequation = "CPA"\n'
	at := lined('cpa_decanter', '[model]') + 3
	for body, why in {
		'a = "water"\nb = "ethanol"\nk = "0"':                           'ethanol is not one of the components'
		'a = "water"\nb = "water"\nk = "0"':                             'this one is water twice'
		'a = "water"\nb = "methanol"':                                   'a pair gives k, or epsilon and beta, or all three'
		'a = "water"\nb = "methanol"\nepsilon = "2000 K"':               'a cross association needs both epsilon and beta'
		'a = "water"\nb = "methanol"\nk = "0.1 m"':                      'k'
		'a = "water"\nb = "methanol"\nepsilon = "2000 m"\nbeta = "0.1"': 'epsilon'
		'a = "water"\nb = "methanol"\nk = "0"\nkij = "0"':               'kij'
	} {
		text := with('cpa_decanter', head, head + '\n[[model.eos_pairs]]\n${body}\n')
		load(text) or {
			assert err is FlowsheetError, err.msg()
			e := err as FlowsheetError
			assert e.line >= at && e.line <= at + 4, '${body}: line ${e.line}: ${err.msg()}'
			assert e.key.starts_with('model.eos_pairs'), '${body}: ${e.key}'
			assert e.reason.contains(why) || e.key.ends_with(why), '${body}: ${err.msg()}'
			continue
		}
		assert false, 'accepted: ${body}'
	}
	lkp := with('lkp_gas', 'equation = "LKP"', 'equation = "LKP"\n\n[[model.eos_pairs]]\na = "methane"\nb = "ethane"\nepsilon = "100 K"\nbeta = "0.1"')
	refused(lkp, lined('lkp_gas', 'equation =') + 5, 'model.eos_pairs[0].epsilon', 'LKP has no association',
		'')
}

fn test_a_wrong_mixing_rule_is_refused_at_its_line() {
	at := lined('mhv2_nrtl', 'mixing =')
	rule := 'mixing = "MHV2"'
	refused(with('mhv2_nrtl', rule, 'mixing = "MHV3"'), at, 'model.mixing', 'no mixing rule MHV3',
		'MHV2')
	refused(with('mhv2_nrtl', rule, 'mixing = "PSRK"'), at, 'model.mixing', 'PSRK is its own model',
		'')
	refused(with('mhv2_nrtl', 'format = 8', 'format = 7'), at, 'model.mixing', 'needs format 8',
		'')
	refused(with('mhv2_nrtl', 'equation = "SRK"\n', ''), at - 1, 'model.mixing', 'a mixing rule is a cubic equation’s',
		'')
	refused(with('mhv2_nrtl', 'equation = "SRK"', 'equation = "LKP"'), at - 1, 'model.equation',
		"LKP isn't a cubic", '')
	refused(with('mhv2_nrtl', 'liquid = "NRTL"\n', ''), at, 'model.mixing', 'a mixing rule needs a liquid',
		'')
	refused(with('mhv2_nrtl', 'liquid = "NRTL"', 'liquid = "NTRL"'), at + 1, 'model.liquid', 'no activity model NTRL',
		'NRTL')
	for key, why in {
		'kij = true':           "mixes a from the liquid's Gᴱ, in place of kᵢⱼ"
		'vapour = "ideal gas"': "vapour is a γ–φ fluid's"
		'poynting = true':      "poynting is a γ–φ fluid's"
		'rule = "ECR"':         "rule is CPA's"
		'missing = "maybe"':    'missing is "refuse" or "ideal"'
	} {
		refused(with('mhv2_nrtl', 'liquid = "NRTL"', 'liquid = "NRTL"\n${key}'), at + 2, 'model.${key.all_before(' ')}',
			why, '')
	}
	hv := with('mhv2_nrtl', rule, 'mixing = "HV"').replace('liquid = "NRTL"', 'liquid = "NRTL"\n\n[[model.eos_pairs]]\na = "acetone"\nb = "water"\nk = "0.1"')
	refused(hv, at + 4, 'model.eos_pairs', "kᵢⱼ pairs are Wong–Sandler's, and HV has none", '')
	// A cubic with a liquid and no rule: a γ–φ fluid has no equation.
	refused(with('mhv2_nrtl', '${rule}\n', ''), at, 'model.liquid', 'needs its mixing rule', '')
	unifac := with('mhv2_nrtl', 'liquid = "NRTL"', 'liquid = "UNIFAC"\n\n[[model.pairs]]\na = "acetone"\nb = "water"\ntau_ab = "1"\ntau_ba = "1"\nalpha = "0.3"')
	refused(unifac, at + 4, 'model.pairs', "UNIFAC's parameters are its groups'", '')
}

// CPA's combining rule by name: each the fluid Database builds with it,
// water–methanol cross-associating by each rule's own strength.
fn test_cpa_rule_by_name() {
	n := [0.45, 0.15, 0.40]
	names := ['water', 'methanol', 'n-hexane']
	for text, rule in {
		'CR-1': eos.Rule.cr1
		'ECR':  .ecr
	} {
		l := load(with('cpa_decanter', 'equation = "CPA"', 'equation = "CPA"\nrule = "${text}"'))!
		assert (l.model.eos or { panic('no eos') }).rule == text
		want := db.cpa(names, rule: rule)!
		a := l.fluid.model.phase(300.0, 1e5, n, .liquid)!
		b := want.fluid.model.phase(300.0, 1e5, n, .liquid)!
		assert bits(a.ln_phi) == bits(b.ln_phi), text
	}
	cr1 := load(with('cpa_decanter', 'equation = "CPA"', 'equation = "CPA"\nrule = "CR-1"'))!.fluid.model.phase(300.0,
		1e5, n, .liquid)!
	ecr := load(with('cpa_decanter', 'equation = "CPA"', 'equation = "CPA"\nrule = "ECR"'))!.fluid.model.phase(300.0,
		1e5, n, .liquid)!
	assert cr1.ln_phi != ecr.ln_phi
}

// What the database refuses after the file's own checks lands at the key it
// concerns: an unknown compound at the names, a pair given twice at the
// pairs.
fn test_the_databases_refusals_at_their_keys() {
	names := lined('cpa_decanter', 'names =')
	refused(with('cpa_decanter', '"n-hexane"]', '"no such thing"]'), names, 'components.names',
		'no such thing', '')
	pair := '\n[[model.eos_pairs]]\na = "water"\nb = "methanol"\nk = "-0.05"\n'
	twice := with('cpa_decanter', '[model]\nequation = "CPA"\n', '[model]\nequation = "CPA"\n' + pair +
		pair)
	if _ := load(twice) {
		assert false, 'a pair given twice loaded'
	} else {
		e := err as FlowsheetError
		assert e.key.starts_with('model.eos_pairs') && e.reason.contains('twice'), err.msg()
	}
	nrtl := '\n[[model.pairs]]\na = "acetone"\nb = "water"\ntau_ab = "1"\ntau_ba = "1"\nalpha = "0.3"\n'
	again := with('mhv2_nrtl', 'liquid = "NRTL"\n', 'liquid = "NRTL"\n' + nrtl + nrtl)
	if _ := load(again) {
		assert false, 'a liquid pair given twice loaded'
	} else {
		e := err as FlowsheetError
		assert e.key.starts_with('model.pairs') && e.reason.contains('twice'), err.msg()
	}
}

// A cubic with a rule takes a γ–φ fluid's `missing`: a pair NRTL's bank
// lacks is refused, or ideal.
fn test_a_rules_missing_pair() {
	text := with('mhv2_nrtl', 'names = ["acetone", "methanol", "water"]', 'names = ["water", "methanol", "n-hexane"]').replace('acetone = 0.3',
		'n-hexane = 0.3')
	refused(text, lined('mhv2_nrtl', 'liquid ='), 'model.liquid', "doesn't list Water with N-hexane",
		'')
	l := load(text.replace('liquid = "NRTL"', 'liquid = "NRTL"\nmissing = "ideal"'))!
	pair := l.model.pairs.filter(it.a == 'water' && it.b == 'n-hexane')[0]
	assert pair.source == 'none listed: an ideal pair'
	assert pair.parameters.map(it.text) == ['0', '0', '0.3']
}
