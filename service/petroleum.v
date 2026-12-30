module service

import components
import flowsheet

// A file's own components (M16's D8 to D11): its petroleum cuts, [cut.NAME], and its
// distillation curves, [assay.NAME], each listed by its name beside the compounds the
// data has. A curve's name stands for its cuts, each called by it and a number.

// petroleum_names are the document's own cuts and curves, by their names, and which of
// the two tables each is.
fn petroleum_names(spans []Span) map[string]string {
	mut out := map[string]string{}
	for sp in spans {
		if sp.kind == .table && sp.keys.len == 2
			&& sp.keys[0].name in flowsheet.petroleum_tables {
			out[sp.keys[1].name] = sp.keys[0].name
		}
	}
	return out
}

// Oil is a word that names a cut or a curve: which of them, and what comes after its
// name, the _2 of a curve's second cut.
struct Oil {
	name string
	kind NameKind
	tail string
}

// oil_of is the cut or curve a word names, if it does.
fn oil_of(word string, names map[string]string) ?Oil {
	if table := names[word] {
		return Oil{
			name: word
			kind: if table == 'cut' { NameKind.cut } else { NameKind.assay }
		}
	}
	name := word.all_before_last('_')
	k := word.all_after_last('_')
	if names[name] or { '' } == 'assay' && k.int() > 0 && k == k.int().str() {
		return Oil{name, .assay, '_${k}'}
	}
	return none
}

// oil_at is an occurrence of a cut or curve written over some bytes, if they name one.
fn oil_at(word string, start int, end int, names map[string]string) ?Occurrence {
	x := oil_of(word, names)?
	return Occurrence{
		kind:  x.kind
		name:  x.name
		start: start
		end:   end
		tail:  x.tail
	}
}

// own_oil is one of a file's own components as reflux/components gives it, from its
// last load: a cut as a compound is given, with what it was measured by; a curve with
// each of its cuts so. none if the name is neither's there.
fn own_oil(name string, l flowsheet.Loaded, set UnitSet) ?string {
	for c in l.petroleum.cuts {
		if c.name == name {
			return '{"as":${str_json(name)},"table":"cut",${compound_json(cut_compound(c), set)[1..]}'
		}
	}
	for a in l.petroleum.assays {
		if a.name == name {
			cuts := a.cuts.map(compound_json(cut_compound(it), set)).join(',')
			return '{"as":${str_json(name)},"table":"assay","name":${str_json(name)},"cuts":[${cuts}]}'
		}
	}
	return none
}

// cut_compound is a cut as reflux/compounds gives a compound: no CAS number or formula,
// its constants each with where it comes from, and the models that take it.
fn cut_compound(c components.Cut) Compound {
	r := c.record()
	return Compound{
		name:      c.name
		models:    [
			Coverage{'PR, SRK', true, source_of(r, 'tc')},
			Coverage{'LKP', true, source_of(r, 'tc')},
		]
		constants: [
			Constant{'boiling point', c.tb, 'K', source_of(r, 'tb')},
			Constant{'specific gravity', c.sg, '', if c.assay == '' {
				r.source
			} else {
				"the curve's Watson K"
			}},
			Constant{'Watson K', c.watson, '', 'its boiling point and specific gravity'},
			Constant{'molar mass', c.mw, 'kg/mol', source_of(r, 'mw')},
			Constant{'Tc', c.tc, 'K', source_of(r, 'tc')},
			Constant{'Pc', c.pc, 'Pa', source_of(r, 'pc')},
			Constant{'omega', c.omega, '', source_of(r, 'omega')},
		]
	}
}

// oil_text is a cut or a curve for a hover, as the last flowsheet loaded has it.
fn (s &Server) oil_text(name string, table string, st &State) string {
	what := if table == 'cut' {
		'**petroleum cut ${name}**'
	} else {
		'**distillation curve ${name}**'
	}
	l := st.loaded or { return what }
	for c in l.petroleum.all() {
		if c.name == name {
			return '${what}\n\n${s.cut_line(c)}'
		}
	}
	for a in l.petroleum.assays {
		if a.name == name {
			mut lines := ['${what}\n\nWatson K ${sig(a.watson)}, ${a.cuts.len} cuts:']
			for c in a.cuts {
				lines << '- ${c.name}: ${s.cut_line(c)}'
			}
			return lines.join('\n')
		}
	}
	return what
}

// cut_line is where a cut boils, how dense it is, and what was made of that.
fn (s &Server) cut_line(c components.Cut) string {
	return 'boils at ${shown(c.tb, .temperature, s.units)}, SG ${sig(c.sg)}, ${sig(1e3 * c.mw)} g/mol, Tc ${shown(c.tc, .temperature, s.units)}, Pc ${shown(c.pc, .pressure, s.units)}, ω ${sig(c.omega)}'
}
