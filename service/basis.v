module service

import components
import flowsheet
import json2
import kinetics
import quantity

// The basis queries (M14 step 3, D17): what the basis editors show beside
// the text. reflux/compounds searches the data root's compounds and says
// which models have parameters for each; reflux/model is the file's model as
// its report has it, with the coverage of its compounds and pairs;
// reflux/reaction reads a chemical equation, balances it or offers the
// balanced one, and gives ΔH°, ΔG° and K at a T. Each value says where it
// comes from.

// Compound is one of the catalogue's compounds: its names, formula, and the
// models that have parameters for it, each with its source.
pub struct Compound {
pub:
	cas     string
	name    string
	formula string
	aliases []string
	models  []Coverage
	// Step 8, for the Components editor's columns and its inspector: the
	// structural formula and SMILES as the file has them, the constants
	// each with its source, and the compound's file.
	structure string
	smiles    string
	constants []Constant
	file      string
}

// Constant is one of a compound's constants, in SI, or none where its file
// lacks it, and where it comes from.
pub struct Constant {
pub:
	name   string
	value  ?f64
	unit   string
	source string
}

// Coverage is a model's parameters for a compound or a pair: whether it
// has them, and from where, or why not.
pub struct Coverage {
pub:
	model  string
	has    bool
	source string
}

// most_found is the most compounds a search answers.
const most_found = 50

// catalogue is every compound of the data root, read once a session.
fn (mut s Server) catalogue() ![]Compound {
	if s.compounds.len > 0 {
		return s.compounds
	}
	s.open_db()
	db := s.db or { return error("the component data can't be opened") }
	pcsaft := components.read_pcsaft(components.parameters_file(db.root, 'pcsaft.toml')) or {
		components.PcSaftFile{}
	}
	cpa := components.read_cpa(components.parameters_file(db.root, 'cpa.toml')) or {
		components.CpaFile{}
	}
	psrk := components.read_psrk(components.parameters_file(db.root, 'psrk.toml')) or {
		components.PsrkFile{}
	}
	mut saft := map[string]string{}
	for c in pcsaft.compounds {
		saft[c.cas] = c.source_name
	}
	mut refused := map[string]string{}
	for c in pcsaft.refused {
		refused[c.cas] = c.why
	}
	mut assoc := map[string]string{}
	for c in cpa.compounds {
		assoc[c.cas] = c.source_name
	}
	data := Coverages{
		psrk:    psrk
		saft:    saft
		refused: refused
		assoc:   assoc
	}
	mut out := []Compound{}
	for e in db.list() {
		r := db.find(e.cas) or { continue }
		out << compound_of(db, r, e.aliases, data)
	}
	s.compounds = out
	return out
}

// Coverages are the parameter files' compounds, by CAS number, for each
// compound's coverage.
struct Coverages {
	psrk    components.PsrkFile
	saft    map[string]string
	refused map[string]string
	assoc   map[string]string
}

// compound_of is a record as reflux/compounds gives it.
fn compound_of(db components.Database, r components.Record, aliases []string, data Coverages) Compound {
	e := r.ids
	psrk := data.psrk
	saft := data.saft
	refused := data.refused
	assoc := data.assoc
	formula := if f := r.formula() { f.str() } else { '' }
	cubic := r.constants.tc != none && r.constants.pc != none && r.constants.omega != none
	mut models := [
		Coverage{'PR, SRK', cubic, if cubic {
			r.sources['constants.tc'] or { r.source }
		} else {
			'no Tc, Pc or ω'
		}},
		Coverage{'UNIFAC', r.groups.unifac_vle.len > 0, if r.groups.unifac_vle.len > 0 {
			"ChemSep's UNIFAC groups"
		} else {
			'no UNIFAC groups'
		}},
		Coverage{'UNIFAC (LLE)', r.groups.unifac_lle.len > 0, if r.groups.unifac_lle.len > 0 {
			"ChemSep's UNIFAC-LLE groups"
		} else {
			'no UNIFAC-LLE groups'
		}},
		Coverage{'Dortmund', r.groups.modified_unifac.len > 0, if r.groups.modified_unifac.len > 0 {
			"ChemSep's Dortmund groups"
		} else {
			'no Dortmund groups'
		}},
		Coverage{'PSRK', e.cas in psrk.molecules, if e.cas in psrk.molecules {
			psrk.summary
		} else {
			'no PSRK groups'
		}},
		Coverage{'PC-SAFT', e.cas in saft, if n := saft[e.cas] {
			n
		} else if why := refused[e.cas] {
			why
		} else {
			'no parameters'
		}},
		Coverage{'CPA', e.cas in assoc, assoc[e.cas] or { 'no parameters' }},
	]
	if e.cas == '7732-18-5' {
		models << Coverage{'IAPWS-95, IF97', true, 'IAPWS'}
	}
	c := r.constants
	path := db.path_of(e.cas) or { '' }
	rel := if path.starts_with(db.root) { path[db.root.len..].trim_left('/\\') } else { path }
	return Compound{
		cas:       e.cas
		name:      r.name
		formula:   formula
		aliases:   aliases
		models:    models
		structure: e.structure or { '' }
		smiles:    e.smiles or { '' }
		constants: [
			Constant{'molar mass', c.mw, 'kg/mol', source_of(r, 'mw')},
			Constant{'Tc', c.tc, 'K', source_of(r, 'tc')},
			Constant{'Pc', c.pc, 'Pa', source_of(r, 'pc')},
			Constant{'omega', c.omega, '', source_of(r, 'omega')},
			Constant{'Tb', c.tb, 'K', source_of(r, 'tb')},
		]
		file:      rel.replace('\\', '/')
	}
}

// source_of is where a record's constant comes from.
fn source_of(r components.Record, key string) string {
	return r.sources['constants.${key}'] or { r.source }
}

// search is the catalogue's compounds a query finds, by name, alias, formula
// or CAS number, ignoring case: whole matches first, then those starting
// with it, then those holding it, each in the catalogue's order.
pub fn (mut s Server) search(query string) ![]Compound {
	all := s.catalogue()!
	q := query.trim_space().to_lower()
	if q == '' {
		return all[..if all.len < most_found { all.len } else { most_found }]
	}
	mut ranked := [][]Compound{len: 3}
	for c in all {
		words := [c.name, c.formula, c.cas, ...c.aliases].map(it.to_lower())
		rank := if words.any(it == q) {
			0
		} else if words.any(it.starts_with(q)) {
			1
		} else if words.any(it.contains(q)) {
			2
		} else {
			continue
		}
		ranked[rank] << c
	}
	mut out := []Compound{}
	for mut r in ranked {
		// The nearest first, the least besides what was typed: n-butane for butane.
		r.sort_with_compare(fn (a &Compound, b &Compound) int {
			if a.name.len != b.name.len {
				return a.name.len - b.name.len
			}
			return compare_strings(a.name, b.name)
		})
		for c in r {
			if out.len < most_found {
				out << c
			}
		}
	}
	return out
}

fn compound_json(c Compound, set UnitSet) string {
	models := c.models.map('{"model":${str_json(it.model)},"has":${it.has},"source":${str_json(it.source)}}')
	constants := c.constants.map(constant_json(it, set))
	return '{"cas":${str_json(c.cas)},"name":${str_json(c.name)},"formula":${str_json(c.formula)},"aliases":[${c.aliases.map(str_json(it)).join(',')}],"models":[${models.join(',')}],"structure":${str_json(c.structure)},"smiles":${str_json(c.smiles)},"constants":[${constants.join(',')}],"file":${str_json(c.file)}}'
}

// constant_json is a constant in SI and as the session's set shows it
// (`shown`): a temperature or pressure in the set's unit, a molar mass in
// g/mol whatever the set (the chemist's), any other as in SI; null where
// the file lacks it.
fn constant_json(k Constant, set UnitSet) string {
	dim := match k.unit {
		'K' { ?quantity.Dimension(quantity.Dimension.temperature) }
		'Pa' { ?quantity.Dimension(quantity.Dimension.pressure) }
		else { none }
	}
	mut unit := k.unit
	mut in_value := ?f64(k.value)
	if d := dim {
		unit = display_unit(set, d)
		if v := k.value {
			in_value = in_unit(v, d, unit) or { v }
		}
	} else if k.unit == 'kg/mol' {
		if g := quantity.unit('g/mol') {
			unit = 'g/mol'
			if v := k.value {
				in_value = v / g.scale
			}
		}
	}
	value := if v := k.value { json_number(v) } else { 'null' }
	in_set := if v := in_value { json_number(v) } else { 'null' }
	return '{"name":${str_json(k.name)},"value":${value},"unit":${str_json(k.unit)},"shown":{"value":${in_set},"unit":${str_json(unit)}},"source":${str_json(k.source)}}'
}

// compounds_request is the catalogue's compounds a query finds, or given a
// document, its own compounds in its order, each with the name the file
// gives it (`as`), found in its own data directories too, or why not.
fn (mut s Server) compounds_request(params json2.Any) !string {
	if field(params, 'textDocument') != none {
		uri := s.uri_of(params)!
		return s.own_compounds(uri)
	}
	query := if q := field(params, 'query') { q.str() } else { '' }
	found := s.search(query) or { return rpc_error(internal_error, err.msg()) }
	return '{"compounds":[${found.map(compound_json(it, s.units)).join(',')}]}'
}

// own_compounds is a document's compounds: from its last load where it has
// the same names, else each looked up in the data root.
fn (mut s Server) own_compounds(uri string) !string {
	doc := s.docs[uri] or { return rpc_error(invalid_params, '${uri} is not open') }
	st := s.state(uri) or { return rpc_error(invalid_params, '${uri} is not open') }
	listed := component_names(doc.text, st)
	s.open_db()
	db := s.db or { return rpc_error(internal_error, "the component data can't be opened") }
	// This text's load only: the last load's records may be another list,
	// and are used only if they're as many as the names (below).
	mut records := []components.Record{}
	if st.checked.clean {
		if l := st.checked.loaded {
			records = l.context.records.clone()
		}
	}
	oils := petroleum_names(st.checked.spans)
	data := Coverages{}
	mut out := []string{cap: listed.len}
	for i, n in listed {
		if n in oils {
			if l := st.loaded {
				if x := own_oil(n, l, s.units) {
					out << x
					continue
				}
			}
			out << '{"as":${str_json(n)},"table":${str_json(oils[n])},"why":"the file has not loaded since it was put in: its diagnostics say why"}'
			continue
		}
		r := if records.len == listed.len {
			records[i]
		} else {
			db.find(n) or {
				out << '{"as":${str_json(n)},"why":${str_json(err.msg())}}'
				continue
			}
		}
		full := s.catalogue_entry(r.ids.cas) or { compound_of(db, r, r.ids.aliases, data) }
		out << '{"as":${str_json(n)},${compound_json(full, s.units)[1..]}'
	}
	return '{"compounds":[${out.join(',')}]}'
}

// catalogue_entry is a compound of the data root's, with its coverage.
fn (mut s Server) catalogue_entry(cas string) ?Compound {
	all := s.catalogue() or { return none }
	for c in all {
		if c.cas == cas {
			return c
		}
	}
	return none
}

// model_request is a document's model as its last load built it: the
// report's model section, each named model's, which of its pairs have
// parameters, and the streams it's the model of, for the tree.
fn (mut s Server) model_request(params json2.Any) !string {
	uri := s.uri_of(params)!
	st := s.state(uri) or { return 'null' }
	l := st.loaded or {
		return '{"model":null,"why":"the file has not loaded yet: its diagnostics say why"}'
	}
	// As the file writes them, as the report's pairs do, a curve's cuts each by its own.
	comps := l.names
	mut pairs := []string{}
	for i in 0 .. comps.len {
		for j in i + 1 .. comps.len {
			mut source := ''
			for p in l.model.pairs {
				if (p.a == comps[i] && p.b == comps[j]) || (p.a == comps[j] && p.b == comps[i]) {
					source = p.source
				}
			}
			pairs << '{"a":${str_json(comps[i])},"b":${str_json(comps[j])},"has":${source != ''},"source":${str_json(source)}}'
		}
	}
	models := l.models.map('{"name":${str_json(it.name)},"report":${json2.encode(it.report)}}')
	stale := if st.checked.clean { 'false' } else { 'true' }
	streams := l.sheet.stream_names().map(str_json(it))
	return '{"model":${json2.encode(l.model)},"models":[${models.join(',')}],"pairs":[${pairs.join(',')}],"streams":[${streams.join(',')}],"stale":${stale}}'
}

// reaction_request reads an equation over a document's components, or the
// components named, and gives its balance and its standard values at T.
fn (mut s Server) reaction_request(params json2.Any) !string {
	text := need_string(params, '', 'equation')!
	t_text := if t := field(params, 'T') { t.str() } else { '298.15 K' }
	t := quantity.parse(t_text, .temperature) or {
		return rpc_error(invalid_params, 'T: ${err.msg()}')
	}
	mut species := []kinetics.Species{}
	if td := field(params, 'textDocument') {
		uri := need_string(td, 'textDocument.', 'uri')!
		st := s.state(uri) or { return rpc_error(invalid_params, '${uri} is not open') }
		l := st.loaded or {
			return rpc_error(invalid_params, '${uri} has not loaded: its diagnostics say why')
		}
		species = l.context.records.map(flowsheet.species_of(it))
	} else {
		named := need_array(params, '', 'components')!
		s.open_db()
		db := s.db or { return rpc_error(internal_error, "the component data can't be opened") }
		for n in named {
			r := db.find(n.str()) or { return rpc_error(invalid_params, err.msg()) }
			species << flowsheet.species_of(r)
		}
	}
	r := kinetics.parse_equation('', text, species) or {
		if err is kinetics.ReactionError {
			imbalances := err.imbalances.map('{"element":${str_json(it.element)},"left":${str_json(it.left.str())},"right":${str_json(it.right.str())}}')
			return '{"balanced":false,"why":${str_json(err.msg())},"column":${err.column},"imbalances":[${imbalances.join(',')}],"suggestion":${str_json(err.balanced)}}'
		}
		return '{"balanced":false,"why":${str_json(err.msg())}}'
	}
	terms := r.written.map(str_json(it))
	nu := r.nu.map(json_number(it))
	std := r.standard(species, t) or {
		return '{"balanced":true,"species":[${terms.join(',')}],"nu":[${nu.join(',')}],"standard":null,"why":${str_json(err.msg())}}'
	}
	source := "ideal gas from the components' ΔH°f, S° and Cp (ChemSep), K at 1 bar"
	return '{"balanced":true,"species":[${terms.join(',')}],"nu":[${nu.join(',')}],"standard":{"T":${json_number(std.t)},"dH":${json_number(std.dh)},"dS":${json_number(std.ds)},"dG":${json_number(std.dg)},"ln_K":${json_number(std.ln_k)},"source":${str_json(source)}}}'
}
