module service

import expr
import flowsheet
import quantity

// Completion (M14 step 3, criterion 5): at a key, the keys the table's unit
// type or stream reads; inside a value, what its reader takes: a unit type,
// a choice's words, the file's streams or components, a quantity's units,
// an expression's names, and after in only the units of the value's
// dimension.

// Item is a completion: its label, LSP's kind, and a line about it.
pub struct Item {
pub:
	label  string
	kind   int // LSP's CompletionItemKind
	detail string
}

const k_function = 3
const k_variable = 6
const k_property = 10
const k_unit = 11
const k_value = 12
const k_keyword = 14
const k_reference = 18
const k_enum_member = 20
const k_constant = 21

// complete is what may go at a byte offset of a document.
pub fn (mut s Server) complete(uri string, offset int) []Item {
	doc := s.docs[uri] or { return [] }
	st := s.state(uri) or { return [] }
	text := doc.text
	spans := st.checked.spans
	// Inside a string value.
	for sp in spans {
		if sp.kind !in [.entry, .element] || sp.value != .text {
			continue
		}
		a, b, _ := string_content(text, sp)
		if offset < a || offset > b {
			continue
		}
		return s.complete_value(text, sp, offset, st)
	}
	// At a key: only blanks and a key's start before the offset on its line.
	mut i := offset
	for i > 0 && text[i - 1] != `\n` {
		i--
	}
	before := text[i..offset]
	if before.trim_left(' \t').bytes().all(it.is_letter() || it.is_digit() || it == `_`) {
		table := table_at(spans, offset) or { return [] }
		return s.complete_key(text, table, spans, st)
	}
	return []
}

// table_at is the path of the table a line at offset is in.
fn table_at(spans []Span, offset int) ?string {
	mut path := ?string(none)
	for sp in spans {
		if sp.start > offset {
			break
		}
		if sp.kind in [.table, .array_table] {
			path = sp.path
		}
	}
	return path
}

fn (mut s Server) complete_key(text string, table string, spans []Span, st &State) []Item {
	parts := table.split('.')
	mut keys := []flowsheet.UnitKey{}
	if parts.len == 2 && parts[0] == 'unit' {
		kind := value_text_of(text, spans, '${table}.type') or { return [] }
		keys = s.unit_keys(kind, st)
		// A unit's own ports, which a column names by its feeds and draws.
		if l := st.loaded {
			for u in l.sheet.units {
				if u.unit.name == parts[1] {
					for p in u.unit.inlet_ports() {
						keys << flowsheet.UnitKey{
							key:  p
							kind: .stream
						}
					}
					for p in u.unit.outlet_ports() {
						keys << flowsheet.UnitKey{
							key:  p
							kind: .stream
						}
					}
				}
			}
		}
	} else if parts.len == 2 && parts[0] in ['feed', 'estimate'] {
		keys = flowsheet.stream_keys()
	} else if parts.len == 2 && parts[0] == 'loop' {
		keys = flowsheet.loop_keys()
	} else if parts.len == 2 && parts[0] == 'cut' {
		keys = flowsheet.cut_keys()
	} else if parts.len == 2 && parts[0] == 'assay' {
		keys = flowsheet.assay_keys()
	} else {
		return []
	}
	mut present := map[string]bool{}
	for sp in spans {
		if sp.kind == .entry && sp.path.starts_with(table + '.') {
			present[sp.path.all_after(table + '.').all_before('.').all_before('[')] = true
		}
	}
	mut out := []Item{}
	mut seen := map[string]bool{}
	for k in keys {
		if k.key in present || k.key in seen {
			continue
		}
		// One of a choice whose other key is there is no choice left.
		if k.one_of.any(it in present) {
			continue
		}
		seen[k.key] = true
		mut detail := what_read(flowsheet.Read{
			kind:  k.kind
			dim:   k.dim
			named: k.named
		})
		if k.one_of.len > 0 {
			detail += '; one of ${k.one_of.join(', ')}'
		}
		out << Item{k.key, k_property, detail}
	}
	return out
}

// unit_keys are a unit type's keys, in this document's context if it loaded.
fn (s &Server) unit_keys(kind string, st &State) []flowsheet.UnitKey {
	ctx := if l := st.loaded { l.context } else { flowsheet.Context{} }
	return flowsheet.unit_keys(kind, s.makers, ctx)
}

// value_text_of is a string value's text at a path.
fn value_text_of(text string, spans []Span, path string) ?string {
	for sp in spans {
		if sp.path == path && sp.kind == .entry && sp.value == .text {
			return content(text, sp).str()
		}
	}
	return none
}

fn (mut s Server) complete_value(text string, sp Span, offset int, st &State) []Item {
	key := if sp.keys.len > 0 { sp.keys[sp.keys.len - 1].name } else { '' }
	parts := sp.path.split('.')
	mut r := read_of(st.reads, sp.path) or { flowsheet.Read{} }
	if r.key == '' && parts.len == 3 && parts[0] == 'unit' {
		// A key this load didn't reach: what the unit type reads it as.
		if kind := value_text_of(text, st.checked.spans, 'unit.${parts[1]}.type') {
			for k in s.unit_keys(kind, st) {
				if k.key == key {
					r = flowsheet.Read{
						key:   sp.path
						kind:  k.kind
						dim:   k.dim
						named: k.named
					}
				}
			}
		}
	}
	if parts.len == 3 && parts[0] == 'unit' && key == 'type' {
		return flowsheet.unit_types(s.makers).map(Item{it, k_enum_member, 'a unit type'})
	}
	if r.key == '' {
		return []
	}
	c := content(text, sp)
	mut k := 0
	for k < c.runes.len && c.at[k] < offset {
		k++
	}
	before := c.runes[..k].string()
	match r.kind {
		.choice {
			return r.words.map(Item{it, k_enum_member, 'one of ${r.words.join(', ')}'})
		}
		.stream {
			return stream_names(text, st).map(Item{it, k_reference, 'a stream'})
		}
		.species {
			return component_names(text, st).map(Item{it, k_value, 'a component'})
		}
		.quantity {
			n := r.named or { return [] }
			if before.trim_space().contains(' ') || before.ends_with(' ') {
				return quantity.units(n).map(Item{it, k_unit, n.name()})
			}
			return []
		}
		.expression, .equation {
			return s.complete_expression(text, before, st)
		}
		else {
			return []
		}
	}
}

// complete_expression is what may follow an expression's text so far: after
// in, the units of the value's dimension; inside [ ], the components; else
// its names.
fn (s &Server) complete_expression(text string, before string, st &State) []Item {
	words := before.trim_right(' ').split(' ').filter(it != '')
	typing := !before.ends_with(' ')
	// The word before the one being typed, or the last if none is.
	prev := if typing && words.len >= 2 {
		words[words.len - 2]
	} else if !typing && words.len >= 1 {
		words[words.len - 1]
	} else {
		''
	}
	if prev == 'in' {
		base_at := if typing { words.len - 3 } else { words.len - 2 }
		base := if base_at >= 0 { last_name(words[base_at]) } else { '' }
		if d := dimension_of(base, st) {
			return quantity.units(d).map(Item{it, k_unit, d.name()})
		}
		return []
	}
	last_open := before.last_index('[') or { -1 }
	last_close := before.last_index(']') or { -1 }
	if last_open > last_close {
		mut out := []Item{}
		curves := petroleum_names(st.checked.spans)
		for n in component_names(text, st) {
			if curves[n] == 'assay' {
				out << Item{n, k_value, 'all of a curve'}
				if l := st.loaded {
					for a in l.petroleum.assays.filter(it.name == n) {
						out << a.cuts.map(Item{it.name, k_value, "one of ${n}'s cuts"})
					}
				}
			} else {
				out << Item{n, k_value, 'a component'}
			}
		}
		return out
	}
	mut out := []Item{}
	for d in definitions(st.checked.spans) {
		out << Item{d, k_variable, 'a definition'}
	}
	for c in expr.constants {
		out << Item{c.name, k_constant, c.about}
	}
	for f in expr.functions {
		out << Item{f, k_function, function_about(f)}
	}
	out << Item{'in', k_keyword, "reads a value on a unit's scale"}
	if l := st.loaded {
		for v in l.variables.context.variables {
			out << Item{v.name, k_variable, with_article(v.dim.name())}
		}
		for f in l.variables.context.families {
			out << Item{f.name, k_variable, 'by component, ${f.name}[…]'}
		}
	}
	for v in ['T', 'P'] {
		if !out.any(it.label == v) {
			out << Item{v, k_variable, if v == 'T' { 'the temperature' } else { 'the pressure' }}
		}
	}
	return out
}

// last_name is the name a word ends with: T in '0.0018*(T', feed.T in
// '(feed.T'.
fn last_name(word string) string {
	mut i := word.len
	for i > 0 && (word[i - 1].is_letter() || word[i - 1].is_digit() || word[i - 1] in [
		`_`,
		`.`,
	]) {
		i--
	}
	return word[i..]
}

// dimension_of is a variable's named dimension: T and P's, or a flowsheet
// variable's, if one names it.
fn dimension_of(name string, st &State) ?quantity.Dimension {
	if name == 'T' || name.ends_with('.T') {
		return .temperature
	}
	if name == 'P' || name.ends_with('.P') {
		return .pressure
	}
	l := st.loaded or { return none }
	for v in l.variables.context.variables {
		if v.name == name {
			for d in [quantity.Dimension.temperature, .pressure, .molar_flow, .mass_flow, .volume_flow,
				.power, .molar_enthalpy, .specific_enthalpy] {
				if v.dim.eq(d.dim()) {
					return d
				}
			}
		}
	}
	return none
}

// stream_names are the streams the document names: its feeds, and every
// port's stream, in order and once each.
fn stream_names(text string, st &State) []string {
	mut out := []string{}
	for sp in st.checked.spans {
		if sp.kind == .table && sp.keys.len == 2 && sp.keys[0].name == 'feed' {
			if sp.keys[1].name !in out {
				out << sp.keys[1].name
			}
		}
		if sp.kind in [.entry, .element] && sp.value == .text {
			if r := read_of(st.reads, sp.path) {
				if r.kind == .stream {
					name := content(text, sp).str()
					if name != '' && name !in out {
						out << name
					}
				}
			}
		}
	}
	return out
}

// component_names are the file's components, as [components] names them.
fn component_names(text string, st &State) []string {
	mut out := []string{}
	for sp in st.checked.spans {
		if sp.kind == .element && sp.path.starts_with('components.names[') && sp.value == .text {
			out << content(text, sp).str()
		}
	}
	return out
}
